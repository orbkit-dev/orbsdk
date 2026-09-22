#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build a fake-signed .pkg from an eboot.bin, with the SDK's PkgTool.Core and create-gp4. See doc-12.
#
#   tools/make-pkg.sh --eboot <eboot.bin> --out-dir <dir> --title-id AAAA00000 --title "..." \
#       [--version 01.00] [--content-label LABEL] [--icon <png>] [--sdk <path>] [--extra <src>:<path>]...
#
# Prints "pkg: <path> (<size>)" last.
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

die() { echo "make-pkg: $*" >&2; exit 1; }

EBOOT=""
OUT_DIR=""
TITLE_ID=""
TITLE=""
VERSION="01.00"
CONTENT_LABEL=""
ICON=""
SDK="${ORBSDK_SDK}"
EXTRAS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --eboot)         EBOOT="$2";         shift 2 ;;
    --out-dir)       OUT_DIR="$2";       shift 2 ;;
    --title-id)      TITLE_ID="$2";      shift 2 ;;
    --title)         TITLE="$2";         shift 2 ;;
    --version)       VERSION="$2";       shift 2 ;;
    --content-label) CONTENT_LABEL="$2"; shift 2 ;;
    --icon)          ICON="$2";          shift 2 ;;
    --sdk)           SDK="$2";           shift 2 ;;
    --extra)         EXTRAS+=("$2");     shift 2 ;;
    -h|--help)       sed -n '5,10p' "$0"; exit 0 ;;
    *)               die "unknown argument: $1" ;;
  esac
done

[[ -n "$EBOOT"    ]] || die "--eboot is required"
[[ -n "$OUT_DIR"  ]] || die "--out-dir is required"
[[ -n "$TITLE_ID" ]] || die "--title-id is required"
[[ -n "$TITLE"    ]] || die "--title is required"
[[ -f "$EBOOT"    ]] || die "eboot not found: $EBOOT"

# TITLE_ID is 4 letters + 5 digits; param.sfo and the content ID both embed it.
[[ "$TITLE_ID" =~ ^[A-Z]{4}[0-9]{5}$ ]] || die "TITLE_ID must be AAAA00000, got '$TITLE_ID'"

if [[ "$(uname -s)" == "Darwin" ]]; then
  BINDIR="$SDK/bin/macos"
else
  BINDIR="$SDK/bin/linux"
fi
PKGTOOL="$BINDIR/PkgTool.Core"
CREATE_GP4="$BINDIR/create-gp4"
[[ -x "$PKGTOOL"    ]] || die "PkgTool.Core not found at $PKGTOOL (set OO_PS4_TOOLCHAIN)"
[[ -x "$CREATE_GP4" ]] || die "create-gp4 not found at $CREATE_GP4 (set OO_PS4_TOOLCHAIN)"

# CONTENT_ID layout, copied from every OpenOrbis sample:
#   <6-char publisher>-<TITLE_ID>_00-<16-char label>
if [[ -z "$CONTENT_LABEL" ]]; then
  CONTENT_LABEL="$TITLE_ID"
fi
# tr, not ${x^^}: macOS ships bash 3.2, and an installed SDK runs this with whatever bash is first.
CONTENT_LABEL="$(printf '%s' "$CONTENT_LABEL" | tr '[:lower:]' '[:upper:]')"
CONTENT_LABEL="${CONTENT_LABEL//[^A-Z0-9]/}"
(( ${#CONTENT_LABEL} <= 16 )) || die "--content-label '${CONTENT_LABEL}' is longer than 16 characters"
CONTENT_LABEL="${CONTENT_LABEL}0000000000000000"
CONTENT_LABEL="${CONTENT_LABEL:0:16}"
CONTENT_ID="IV0000-${TITLE_ID}_00-${CONTENT_LABEL}"

export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1

# PkgTool.Core on Linux dlopens OpenSSL 1.x by soname, never 3; the macOS build uses Apple's crypto
# (doc-12). The caller's PS4_PKGTOOL_OPENSSL_LIB first, then the host, then a download.
openssl1x_dir() {
  local dir soname
  # 1.1 first because it is what the OpenOrbis samples were built against; the 1.0 sonames are
  # accepted by the same shim and are what an older or a compat package provides.
  local sonames=(
    libssl.so.1.1 libssl.so.1.0.2 libssl.so.1.0.0 libssl.so.10
    libssl.1.1.dylib libssl.1.0.0.dylib
  )
  # Linux first (the only platform where this is load-bearing), macOS after it. Homebrew's
  # openssl@1.1 is keg-only, so it is never on the default loader path and has to be named;
  # both prefixes are listed because `brew --prefix` is absent on a host without Homebrew.
  local dirs=(
    /nix/store/*-openssl-1.1*/lib
    /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu /usr/lib64 /usr/local/lib /usr/lib
    /opt/homebrew/opt/openssl@1.1/lib /usr/local/opt/openssl@1.1/lib
  )
  local brew_lib
  if command -v brew >/dev/null 2>&1; then
    brew_lib="$(brew --prefix openssl@1.1 2>/dev/null || true)"
    [[ -n "$brew_lib" ]] && dirs=("$brew_lib/lib" "${dirs[@]}")
  fi
  for dir in "${dirs[@]}"; do
    [[ -d "$dir" ]] || continue   # an unmatched /nix/store glob arrives here literally
    for soname in "${sonames[@]}"; do
      [[ -e "$dir/$soname" ]] && { printf '%s\n' "$dir"; return 0; }
    done
  done
  return 1
}

# Ubuntu's security pool still publishes libssl1.1 as a .deb, unpacked into orbsdk's work directory.
fetch_openssl1x() {
  local lib="${ORBSDK_WORK}/orbsdk-openssl11/lib"
  if [[ ! -e "$lib/libssl.so.1.1" ]]; then
    local base=http://security.ubuntu.com/ubuntu/pool/main/o/openssl
    local tmp; tmp="$(mktemp -d)"
    command -v dpkg-deb >/dev/null 2>&1 \
      || die "no OpenSSL 1.x for PkgTool.Core and no dpkg-deb to unpack one; install your distro's OpenSSL 1.1 compat package or set PS4_PKGTOOL_OPENSSL_LIB"
    curl -sSfL --max-time 120 -o "$tmp/index.html" "$base/" \
      || die "cannot reach $base to fetch libssl1.1; set PS4_PKGTOOL_OPENSSL_LIB to a directory holding libssl.so.1.1"
    # Read the saved index rather than piping curl into grep: under `set -o pipefail` a grep that
    # matches nothing takes the whole pipeline's status and the die below would never be reached.
    local deb
    deb="$(LC_ALL=C grep -oE 'libssl1\.1_[^"]*_amd64\.deb' "$tmp/index.html" | LC_ALL=C sort -V | tail -1 || true)"
    [[ -n "$deb" ]] || die "no libssl1.1 .deb listed at $base; set PS4_PKGTOOL_OPENSSL_LIB instead"
    curl -sSfL --max-time 120 -o "$tmp/libssl.deb" "$base/$deb" || die "failed to download $base/$deb"
    dpkg-deb -x "$tmp/libssl.deb" "$tmp/x"
    mkdir -p "$lib"
    # libcrypto too: the shim resolves its symbols out of the same directory and a lone libssl
    # would dlopen and then fail on the first EVP call.
    cp -a "$tmp"/x/usr/lib/x86_64-linux-gnu/lib{ssl,crypto}.so.1.1 "$lib"/
    rm -rf "$tmp"
  fi
  printf '%s\n' "$lib"
}

if [[ -z "${PS4_PKGTOOL_OPENSSL_LIB:-}" ]]; then
  PS4_PKGTOOL_OPENSSL_LIB="$(openssl1x_dir || true)"
fi
if [[ -z "$PS4_PKGTOOL_OPENSSL_LIB" && "$(uname -s)" == "Linux" && "$(uname -m)" == "x86_64" ]]; then
  PS4_PKGTOOL_OPENSSL_LIB="$(fetch_openssl1x)"
fi
if [[ -n "$PS4_PKGTOOL_OPENSSL_LIB" ]]; then
  # Both loader variables, not one per platform: the Linux tool reads LD_LIBRARY_PATH, dyld reads
  # DYLD_LIBRARY_PATH, and setting the one the host ignores costs nothing.
  export LD_LIBRARY_PATH="${PS4_PKGTOOL_OPENSSL_LIB}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  export DYLD_LIBRARY_PATH="${PS4_PKGTOOL_OPENSSL_LIB}${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
elif [[ "$(uname -s)" != "Darwin" ]]; then
  die "no libssl.so.1.1 for PkgTool.Core on $(uname -s)/$(uname -m); install an OpenSSL 1.1 compat package (Fedora/RHEL: compat-openssl11, Arch: openssl-1.1, nix: nixpkgs#openssl_1_1) or set PS4_PKGTOOL_OPENSSL_LIB to the directory holding it"
fi

STAGE="$OUT_DIR/pkg-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/sce_sys" "$STAGE/sce_module"

cp -f "$EBOOT" "$STAGE/eboot.bin"

# libc / libSceFios2 are the two PRXs every OpenOrbis title ships; the loader
# resolves them from /app0/sce_module before falling back to system modules.
for prx in libc libSceFios2; do
  if [[ -f "$SDK/src/modules/$prx.prx" ]]; then
    cp -f "$SDK/src/modules/$prx.prx" "$STAGE/sce_module/$prx.prx"
  fi
done

GP4_FILES=("eboot.bin" "sce_sys/param.sfo")
for prx in libc libSceFios2; do
  [[ -f "$STAGE/sce_module/$prx.prx" ]] && GP4_FILES+=("sce_module/$prx.prx")
done

if [[ -n "$ICON" && -f "$ICON" ]]; then
  cp -f "$ICON" "$STAGE/sce_sys/icon0.png"
  GP4_FILES+=("sce_sys/icon0.png")
fi

EXTRA_DIRS=()
for spec in ${EXTRAS+"${EXTRAS[@]}"}; do
  src="${spec%%:*}"
  targ="${spec#*:}"
  [[ -f "$src" ]] || die "extra file not found: $src"
  mkdir -p "$STAGE/$(dirname "$targ")"
  cp -f "$src" "$STAGE/$targ"
  GP4_FILES+=("$targ")
  # Every ancestor directory of the target, because of the .gp4 quirk below.
  d="$(dirname "$targ")"
  while [[ "$d" != "." && "$d" != "/" ]]; do
    EXTRA_DIRS+=("$d")
    d="$(dirname "$d")"
  done
done

# create-gp4 writes a fixed <rootdir>, and PkgTool.Core refuses a file in a directory it does not
# declare. With --extra, the rootdir is rebuilt from what create-gp4 declared plus every ancestor of
# each extra file (doc-12). Without extras the .gp4 is left as it is.
gp4_patch_rootdir() {
  local gp4="$1"; shift
  [[ "$#" -gt 0 ]] || return 0
  local tmp; tmp="$(mktemp)"
  {
    sed -n '1,/<rootdir>/p' "$gp4"
    {
      # Directories create-gp4 declared, as full paths.
      awk '
        /<rootdir>/ { inr=1; next }
        /<\/rootdir>/ { inr=0 }
        !inr { next }
        {
          line=$0
          if(match(line,/targ_name="[^"]*"/)) {
            name=substr(line,RSTART+11,RLENGTH-12)
            path=(depth>0 ? stack[depth] "/" name : name)
            print path
            if(line ~ /\/>[[:space:]]*$/) next
            stack[++depth]=path
            next
          }
          if(line ~ /<\/dir>/) depth--
        }' "$gp4"
      printf '%s\n' "$@"
    } | LC_ALL=C sort -u | awk -F/ '
        {
          # Close deeper-or-equal levels, then open this one. Paths arrive sorted, so a
          # parent always precedes its children.
          while(open>0 && substr($0,1,length(cur[open])+1)!=(cur[open] "/")) {
            printf("%s</dir>\n",ind(open)); open--
          }
          cur[++open]=$0
          printf("%s<dir targ_name=\"%s\">\n",ind(open),$NF)
        }
        END { while(open>0) { printf("%s</dir>\n",ind(open)); open-- } }
        function ind(n,  s,i) { s="\t\t"; for(i=1;i<n;i++) s=s "\t"; return s }'
    sed -n '/<\/rootdir>/,$p' "$gp4"
  } > "$tmp"
  mv -f "$tmp" "$gp4"
}

SFO="$STAGE/sce_sys/param.sfo"
"$PKGTOOL" sfo_new "$SFO" > /dev/null
sfo_set() { "$PKGTOOL" sfo_setentry "$SFO" "$1" --type "$2" --maxsize "$3" --value "$4" > /dev/null; }
sfo_set APP_TYPE           Integer 4   1
sfo_set APP_VER            Utf8    8   "$VERSION"
sfo_set ATTRIBUTE          Integer 4   0
sfo_set CATEGORY           Utf8    4   gd
sfo_set CONTENT_ID         Utf8    48  "$CONTENT_ID"
sfo_set DOWNLOAD_DATA_SIZE Integer 4   0
sfo_set SYSTEM_VER         Integer 4   0
sfo_set TITLE              Utf8    128 "$TITLE"
sfo_set TITLE_ID           Utf8    12  "$TITLE_ID"
sfo_set VERSION            Utf8    8   "$VERSION"

# create-gp4 records orig_path verbatim, so it must run with the stage as cwd.
(
  cd "$STAGE"
  "$CREATE_GP4" -out pkg.gp4 --content-id="$CONTENT_ID" --files "${GP4_FILES[*]}" > /dev/null
  gp4_patch_rootdir pkg.gp4 ${EXTRA_DIRS+"${EXTRA_DIRS[@]}"}
  "$PKGTOOL" pkg_build pkg.gp4 . > pkg-build.log 2>&1 || {
    cat pkg-build.log >&2
    exit 1
  }
)

PKG="$STAGE/$CONTENT_ID.pkg"
[[ -f "$PKG" ]] || {
  sed -n '1,40p' "$STAGE/pkg-build.log" >&2 2>/dev/null || true
  die "PkgTool.Core produced no $CONTENT_ID.pkg"
}

mv -f "$PKG" "$OUT_DIR/$CONTENT_ID.pkg"
ln -sf "$CONTENT_ID.pkg" "$OUT_DIR/$TITLE_ID.pkg"
echo "pkg: $OUT_DIR/$CONTENT_ID.pkg ($(du -h "$OUT_DIR/$CONTENT_ID.pkg" | cut -f1))"

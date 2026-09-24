#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build a fake-signed .pkg from an eboot.bin: orbis-elf writes the .gp4 and param.sfo, the SDK's
# PkgTool.Core only runs pkg_build. See doc-12; the .gp4 was create-gp4 until ORB-26, param.sfo was
# PkgTool.Core's until ORB-79.3.1 (doc-28).
#
#   tools/make-pkg.sh --eboot <eboot.bin> --out-dir <dir> --title-id AAAA00000 --title "..." \
#       [--version 01.00] [--content-label LABEL] [--icon <png>] [--sdk <path>] [--extra <src>:<path>]...
#       [--sce-module <file>]...   what goes into sce_module/, replacing the SDK's default pair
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
# Repeatable --sce-module <file>: what goes into sce_module/, replacing the default pair. Empty means
# the default. ORB-79.4 is replacing that default with orbsdk's own, and this is how a candidate gets
# onto the console beside the one that works.
SCE_MODULES=()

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
    --sce-module)    SCE_MODULES+=("$2"); shift 2 ;;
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
ORBIS_ELF="$ORBSDK_ROOT/tools/orbis-elf.py"
[[ -x "$PKGTOOL"   ]] || die "PkgTool.Core not found at $PKGTOOL (set OO_PS4_TOOLCHAIN)"
[[ -f "$ORBIS_ELF" ]] || die "orbis-elf.py not found at $ORBIS_ELF"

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

# ⚠ sce_module/ IS NOT OPTIONAL, AND NO IMPORT OF OURS SAYS SO. Measured on the console 2026-09-23
# (ORB-79.1): a package built without these two dies about a millisecond after EXEC, before the crt
# prints anything, with
#
#   [Sysmodule(837) 959] Loading /app0/sce_module/libSceFios2.prx fails (0x80020002)
#   [Sysmodule(837) 961] Copy target/sce_module/libSceFios2.prx to /app0/sce_module.
#   [Sysmodule(837) 720] PRX (libSceFios2) cannot be loaded
#   exception: 0xa0020102 (PRX_SCE_MODULE_LOAD_ERROR)
#
# where 0x80020002 is ENOENT. The same build with the directory present runs to completion, so the
# difference is these files and nothing else in the tree.
#
# WHY THE HOST CANNOT SEE THIS: orbis-elf dump finds neither name in the DT_NEEDED of any image here —
# Sonic3AIR needs ten modules, g1smoke three, g1mod one, g1probe two, and libSceFios2 is in none of
# them. The requirement comes from a system module the loader pulls in on our behalf, resolved out of
# /app0 before the system copy, and a missing file there is fatal rather than a fall-back. So "no image
# imports it" was a true measurement and the wrong conclusion, which is what a console run is for.
#
# ⚠ AND BOTH ARE REQUIRED, INDEPENDENTLY. Measured 2026-09-23 with four packages: libc alone fails on
# Fios2, Fios2 alone fails on libc, and neither the SDK's stub nor orbsdk's changes that. So the two
# requirements are symmetric and unconditional, and the earlier story — that Sony's libc.sprx gets
# loaded as a fallback and drags Fios2 in — was a true fact about libc.sprx and the wrong cause. Which
# component asks is still not established.
#
# They are orbsdk's own since ORB-79.4 (runtime/sce-module/stub.c, 68 KB each, one import). Before that
# they were the OpenOrbis toolchain's and were the last of its binaries inside a shipped package.
# A missing one is fatal here rather than skipped. It used to be `if [[ -f ... ]]`, which built a
# package that installs and then dies at EXEC — the failure above, produced by a build that simply had
# no SDK. A package that cannot launch is not a package.
GP4_FILES=("eboot.bin" "sce_sys/param.sfo")
if (( ${#SCE_MODULES[@]} )); then
  for m in "${SCE_MODULES[@]}"; do
    [[ -f "$m" ]] || die "--sce-module $m does not exist"
    cp -f "$m" "$STAGE/sce_module/$(basename "$m")"
    GP4_FILES+=("sce_module/$(basename "$m")")
  done
else
  # orbsdk's own, from the sysroot (runtime/sce-module, ORB-79.4). These were the OpenOrbis toolchain's
  # until 2026-09-23 and were the last of its binaries inside a shipped package.
  for prx in libc libSceFios2; do
    [[ -f "$ORBSDK_SYSROOT/sce_module/$prx.prx" ]] \
      || die "no $prx.prx in $ORBSDK_SYSROOT/sce_module; run scripts/build-sysroot.sh. The loader needs both in /app0/sce_module and a package without either dies at EXEC with PRX_SCE_MODULE_LOAD_ERROR (ORB-79.1, ORB-79.4)"
    cp -f "$ORBSDK_SYSROOT/sce_module/$prx.prx" "$STAGE/sce_module/$prx.prx"
    GP4_FILES+=("sce_module/$prx.prx")
  done
fi

if [[ -n "$ICON" && -f "$ICON" ]]; then
  cp -f "$ICON" "$STAGE/sce_sys/icon0.png"
  GP4_FILES+=("sce_sys/icon0.png")
fi

for spec in ${EXTRAS+"${EXTRAS[@]}"}; do
  src="${spec%%:*}"
  targ="${spec#*:}"
  [[ -f "$src" ]] || die "extra file not found: $src"
  mkdir -p "$STAGE/$(dirname "$targ")"
  cp -f "$src" "$STAGE/$targ"
  GP4_FILES+=("$targ")
done

# orbis-elf refuses a value that does not fit, where PkgTool.Core dropped the entry and exited 0 (doc-28).
python3 "$ORBIS_ELF" sfo --out "$STAGE/sce_sys/param.sfo" -- \
  APP_TYPE           Integer 4   1                \
  APP_VER            Utf8    8   "$VERSION"       \
  ATTRIBUTE          Integer 4   0                \
  CATEGORY           Utf8    4   gd               \
  CONTENT_ID         Utf8    48  "$CONTENT_ID"    \
  DOWNLOAD_DATA_SIZE Integer 4   0                \
  SYSTEM_VER         Integer 4   0                \
  TITLE              Utf8    128 "$TITLE"         \
  TITLE_ID           Utf8    12  "$TITLE_ID"      \
  VERSION            Utf8    8   "$VERSION"       \
  > /dev/null || die "param.sfo refused; see the message above"

# orig_path is recorded as given and PkgTool.Core resolves it against the .gp4's directory, so both
# run with the stage as cwd. orbis-elf declares every ancestor directory of every file in <rootdir>,
# which is what the deleted gp4_patch_rootdir used to repair after create-gp4 (doc-12).
(
  cd "$STAGE"
  gp4_args=(gp4 --out pkg.gp4 --content-id "$CONTENT_ID")
  for f in "${GP4_FILES[@]}"; do gp4_args+=(--file "$f"); done
  python3 "$ORBIS_ELF" "${gp4_args[@]}" > /dev/null || exit 1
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

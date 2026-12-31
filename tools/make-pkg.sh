#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Make from an eboot.bin what the console of ORBSDK_TARGET installs, with every file that describes the program. doc-12.
# PlayStation 4: a fake-signed .pkg. PlayStation 5: the title's folder, for /data/homebrew (doc-29).
#
#   tools/make-pkg.sh --eboot <eboot.bin> --out-dir <dir> --title-id AAAA00000 --title "..." \
#       [--version 01.00] [--content-label LABEL] [--icon <png>] [--extra <src>:<path>]...
#       [--data <directory>]...    all of it, under its own name
#       [--sce-module <file>]...   what goes into sce_module/, replacing the SDK's own files
#
# Prints "pkg: <path> (<size>)" last, or "app: <folder> (<size>)" on the PlayStation 5.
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
EXTRAS=()
SCE_MODULES=()
DATA=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --eboot)         EBOOT="$2";         shift 2 ;;
    --out-dir)       OUT_DIR="$2";       shift 2 ;;
    --title-id)      TITLE_ID="$2";      shift 2 ;;
    --title)         TITLE="$2";         shift 2 ;;
    --version)       VERSION="$2";       shift 2 ;;
    --content-label) CONTENT_LABEL="$2"; shift 2 ;;
    --icon)          ICON="$2";          shift 2 ;;
    # Ignored. sonic3air's branch still passes it.
    --sdk)           shift 2 ;;
    --extra)         EXTRAS+=("$2");     shift 2 ;;
    --data)          DATA+=("${2%/}");   shift 2 ;;
    --sce-module)    SCE_MODULES+=("$2"); shift 2 ;;
    -h|--help)       orbsdk_usage "$0"; exit 0 ;;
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
[[ "$VERSION" =~ ^[0-9]{2}\.[0-9]{2}$ ]] || die "--version must be 00.00, got '$VERSION'"
(( $(printf '%s' "$TITLE" | wc -c) <= 127 )) || die "--title is longer than 127 bytes"

PKGTOOL="$ORBSDK_PKGTOOL"
ORBIS_ELF="$ORBSDK_ROOT/tools/orbis-elf.py"
if [[ $ORBSDK_TARGET == orbis ]]; then
  [[ -x "$PKGTOOL"   ]] || die "no PkgTool.Core at $PKGTOOL; run scripts/build-pkgtool.sh"
  [[ -f "$ORBIS_ELF" ]] || die "orbis-elf.py not found at $ORBIS_ELF"
fi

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

STAGE="$OUT_DIR/pkg-stage/$TITLE_ID"   # two titles can have one output directory
[[ $ORBSDK_TARGET == orbis ]] || STAGE="$OUT_DIR/$TITLE_ID"
rm -rf "$STAGE"
mkdir -p "$STAGE/sce_sys" "$STAGE/sce_module"

cp -f "$EBOOT" "$STAGE/eboot.bin"

# The loader needs libc.prx in sce_module/, and on the PlayStation 4 libSceFios2.prx, although no image imports them.
# Without one, the title ends at once with PRX_SCE_MODULE_LOAD_ERROR. doc-12, doc-29.
GP4_FILES=("eboot.bin" "sce_sys/param.sfo")
if (( ${#SCE_MODULES[@]} )); then
  for m in "${SCE_MODULES[@]}"; do
    [[ -f "$m" ]] || die "--sce-module $m does not exist"
    cp -f "$m" "$STAGE/sce_module/$(basename "$m")"
    GP4_FILES+=("sce_module/$(basename "$m")")
  done
else
  prxs=(libc); [[ $ORBSDK_TARGET != orbis ]] || prxs+=(libSceFios2)
  for prx in "${prxs[@]}"; do
    [[ -f "$ORBSDK_SYSROOT/sce_module/$prx.prx" ]] \
      || die "no $prx.prx in $ORBSDK_SYSROOT/sce_module; run scripts/build-sdk.sh"
    cp -f "$ORBSDK_SYSROOT/sce_module/$prx.prx" "$STAGE/sce_module/$prx.prx"
    GP4_FILES+=("sce_module/$prx.prx")
  done
fi

[[ -z "$ICON" || -f "$ICON" ]] || die "icon not found: $ICON"
if [[ -n "$ICON" ]]; then
  cp -f "$ICON" "$STAGE/sce_sys/icon0.png"
  GP4_FILES+=("sce_sys/icon0.png")
fi

for d in ${DATA+"${DATA[@]}"}; do
  [[ -d "$d" ]] || die "no such directory: $d"
  while IFS= read -r f; do EXTRAS+=("$d/$f:$(basename "$d")/$f"); done \
    < <(cd "$d" && find . -type f ! -name .DS_Store | sed 's|^\./||' | LC_ALL=C sort)
done
for spec in ${EXTRAS+"${EXTRAS[@]}"}; do
  src="${spec%%:*}"
  targ="${spec#*:}"
  [[ -f "$src" ]] || die "extra file not found: $src"
  mkdir -p "$STAGE/$(dirname "$targ")"
  cp -f "$src" "$STAGE/$targ"
  GP4_FILES+=("$targ")
done

if [[ $ORBSDK_TARGET == prospero ]]; then
  # The fields and values of a title that runs; which of them the console needs is not known (doc-29).
  python3 - "$STAGE/sce_sys/param.json" "$TITLE_ID" "$CONTENT_ID" "$VERSION" "$TITLE" <<'PY'
import json, sys
out, title_id, content_id, version, title = sys.argv[1:]
major, minor = version.split(".")
zero = "0x0000000000000000"
with open(out, "w", encoding="utf-8") as f:
    json.dump({
        "titleId": title_id,
        "contentId": content_id,
        "applicationCategoryType": 0,
        "applicationDrmType": "free",
        "contentVersion": f"{major}.0{minor}.000",
        "masterVersion": version,
        "requiredSystemSoftwareVersion": zero,
        "sdkVersion": zero,
        "localizedParameters": {"defaultLanguage": "en-US", "en-US": {"titleName": title}},
    }, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
  echo "app: $STAGE ($(du -sh "$STAGE" | cut -f1))"
  exit 0
fi

# ATTRIBUTE 0x20: the console's own enter button in the system's dialogs. With 0 it is circle; doc-37.
python3 "$ORBIS_ELF" sfo --out "$STAGE/sce_sys/param.sfo" -- \
  APP_TYPE           Integer 4   1                \
  APP_VER            Utf8    8   "$VERSION"       \
  ATTRIBUTE          Integer 4   32               \
  CATEGORY           Utf8    4   gd               \
  CONTENT_ID         Utf8    48  "$CONTENT_ID"    \
  DOWNLOAD_DATA_SIZE Integer 4   0                \
  SYSTEM_VER         Integer 4   0                \
  TITLE              Utf8    128 "$TITLE"         \
  TITLE_ID           Utf8    12  "$TITLE_ID"      \
  VERSION            Utf8    8   "$VERSION"       \
  > /dev/null || die "param.sfo refused; see the message above"

# orig_path is recorded as given and PkgTool.Core resolves it against the .gp4's directory, so both
# run with the stage as cwd.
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

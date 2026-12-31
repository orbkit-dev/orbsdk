#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build a fake-signed .pkg from an eboot.bin: orbis-elf writes the .gp4 and param.sfo, and PkgTool.Core packs. doc-12.
#
#   tools/make-pkg.sh --eboot <eboot.bin> --out-dir <dir> --title-id AAAA00000 --title "..." \
#       [--version 01.00] [--content-label LABEL] [--icon <png>] [--extra <src>:<path>]...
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
EXTRAS=()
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
    # Ignored. sonic3air's branch still passes it.
    --sdk)           shift 2 ;;
    --extra)         EXTRAS+=("$2");     shift 2 ;;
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

PKGTOOL="$ORBSDK_PKGTOOL"
ORBIS_ELF="$ORBSDK_ROOT/tools/orbis-elf.py"
[[ -x "$PKGTOOL"   ]] || die "no PkgTool.Core at $PKGTOOL; run scripts/build-pkgtool.sh"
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

STAGE="$OUT_DIR/pkg-stage/$TITLE_ID"   # two titles can have one output directory
rm -rf "$STAGE"
mkdir -p "$STAGE/sce_sys" "$STAGE/sce_module"

cp -f "$EBOOT" "$STAGE/eboot.bin"

# The loader needs libc.prx and libSceFios2.prx in sce_module/, although no image imports them. Without either, the title
# ends at once with PRX_SCE_MODULE_LOAD_ERROR. doc-12.
GP4_FILES=("eboot.bin" "sce_sys/param.sfo")
if (( ${#SCE_MODULES[@]} )); then
  for m in "${SCE_MODULES[@]}"; do
    [[ -f "$m" ]] || die "--sce-module $m does not exist"
    cp -f "$m" "$STAGE/sce_module/$(basename "$m")"
    GP4_FILES+=("sce_module/$(basename "$m")")
  done
else
  for prx in libc libSceFios2; do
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

for spec in ${EXTRAS+"${EXTRAS[@]}"}; do
  src="${spec%%:*}"
  targ="${spec#*:}"
  [[ -f "$src" ]] || die "extra file not found: $src"
  mkdir -p "$STAGE/$(dirname "$targ")"
  cp -f "$src" "$STAGE/$targ"
  GP4_FILES+=("$targ")
done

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

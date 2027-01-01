#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build Augustus, the Caesar III engine, for the console that ORBSDK_TARGET names, from upstream's
# sources at the pinned commit. The game's data is not in it: a person copies it to the console, see doc-50. AUGUSTUS_DIR
# names another checkout, which is built as it is.
#
#   ports/augustus/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
#
# --deploy copies the package, or the PlayStation 5's folder, to the console. TITLE_ID and TITLE name another title.
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
# shellcheck source=../../scripts/stale-build.sh
source "${ORBSDK_ROOT}/scripts/stale-build.sh"

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0; TAG=build; HOST="${ORBSDK_CONSOLE:-}"
TITLE_ID="${TITLE_ID:-ORBS10008}"; TITLE="${TITLE:-Augustus}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
usage() { sed -n '10p' "$0" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag)    shift; TAG="${1:?--tag needs text}" ;;
    --host)   shift; HOST="${1:?--host needs an address}" ;;
    --jobs)   shift; JOBS="${1:?--jobs needs a number}" ;;
    *) usage ;;
  esac
  shift
done

PORT="${ORBSDK_ROOT}/ports/augustus"; WORK="${ORBSDK_WORK}/augustus-${ORBSDK_TARGET}"
SRC="${AUGUSTUS_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" augustus)" || exit $?
[[ -f ${SRC}/src/platform/augustus.c ]] || incomplete "no augustus in ${SRC}"
for p in sdl2 sdl2-mixer zlib; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${p}" >/dev/null || incomplete "no current ${p}; run tools/orbis-portlib.sh build ${p}"
done
orbsdk_fresh_build_dir "${WORK}" "${SRC}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

# The engine's own pictures, packed as upstream's releases have them. The packer runs on this computer;
# the three flags are for macOS, which the zlib and libpng in upstream's tree take for the classic Mac OS.
ASSETS="${WORK}/assets"; PACK="${WORK}/pack"
rm -rf "${ASSETS:?}" "${PACK:?}"
mkdir -p "${PACK}"
cp -R "${SRC}/res/assets" "${PACK}/assets"
{ cmake -G Ninja -S "${SRC}/res/asset_packer" -B "${WORK}/packer" -DCMAKE_BUILD_TYPE=Release -DSYSTEM_LIBS=OFF \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "-DCMAKE_C_FLAGS=-Dfdopen=fdopen -include math.h -DPNG_ARM_NEON_OPT=0" \
    && cmake --build "${WORK}/packer" && "${WORK}/packer/asset_packer" "${PACK}"; } \
  > "${WORK}/assets.log" 2>&1 || die "the pictures cannot be packed; see ${WORK}/assets.log"
[[ -d ${PACK}/packed_assets/Graphics ]] || die "no packed pictures; see ${WORK}/assets.log"
mv "${PACK}/packed_assets" "${ASSETS}"

cmake -G Ninja -S "${PORT}" -B "${WORK}/build" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release -DORBIS_BUILD_PKG=ON \
  -DSOURCE="${SRC}" -DASSETS="${ASSETS}" -DVERSION=4.0.0 -DTITLE_ID="${TITLE_ID}" "-DTITLE=${TITLE}" \
  > "${WORK}/configure.log" 2>&1 || { tail -5 "${WORK}/configure.log" >&2; die "configure failed; see ${WORK}/configure.log"; }
cmake --build "${WORK}/build" -j "${JOBS}" > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "build failed; see ${WORK}/make.log"; }

OUT="${WORK}/build"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  printf 'ok       %s\n' "${OUT}/${TITLE_ID}"
  (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
  exit 0
fi
PKG="${OUT}/IV0000-${TITLE_ID}_00-AUGUSTUS00000000.pkg"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${OUT}"
printf 'ok       %s\n' "${PKG}"
(( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --host "${HOST}" \
  --name "augustus-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" || die "deploy failed"

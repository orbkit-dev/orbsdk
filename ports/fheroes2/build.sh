#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build fheroes2, the Heroes of Might and Magic II engine, for the console that ORBSDK_TARGET names, from upstream's
# sources at the pinned commit. The game's data is not in it: a person copies it to the console, see doc-49. FHEROES2_DIR
# names another checkout, which is built as it is.
#
#   ports/fheroes2/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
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
TITLE_ID="${TITLE_ID:-ORBS10007}"; TITLE="${TITLE:-Heroes of Might and Magic II}"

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

PORT="${ORBSDK_ROOT}/ports/fheroes2"; WORK="${ORBSDK_WORK}/fheroes2-${ORBSDK_TARGET}"
SRC="${FHEROES2_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" fheroes2)" || exit $?
[[ -f ${SRC}/src/fheroes2/game/fheroes2.cpp ]] || incomplete "no fheroes2 in ${SRC}"
for p in sdl2 sdl2-mixer zlib; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${p}" >/dev/null || incomplete "no current ${p}; run tools/orbis-portlib.sh build ${p}"
done
command -v msgfmt >/dev/null || incomplete "msgfmt is not on PATH; it is in gettext"
orbsdk_fresh_build_dir "${WORK}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

# The engine's own files: its pictures, maps and translations, and the instruments for the music.
DATA="${WORK}/data"
rm -rf "${DATA:?}" "${WORK:?}/lang"
mkdir -p "${DATA}/files/lang" "${DATA}/maps"
cp -R "${SRC}/files/data" "${SRC}/files/timidity" "${DATA}/files/"
cp "${SRC}"/maps/*.fh2m "${DATA}/maps/"
cp -R "${SRC}/files/lang" "${WORK}/lang"
make -s -C "${WORK}/lang" > "${WORK}/lang.log" 2>&1 || die "the translations do not build; see ${WORK}/lang.log"
cp "${WORK}"/lang/*.mo "${DATA}/files/lang/"

cmake -G Ninja -S "${PORT}" -B "${WORK}/build" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release -DORBIS_BUILD_PKG=ON \
  -DSOURCE="${SRC}" -DDATA="${DATA}" -DTITLE_ID="${TITLE_ID}" "-DTITLE=${TITLE}" \
  > "${WORK}/configure.log" 2>&1 || { tail -5 "${WORK}/configure.log" >&2; die "configure failed; see ${WORK}/configure.log"; }
cmake --build "${WORK}/build" -j "${JOBS}" > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "build failed; see ${WORK}/make.log"; }

OUT="${WORK}/build"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  printf 'ok       %s\n' "${OUT}/${TITLE_ID}"
  (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
  exit 0
fi
PKG="${OUT}/IV0000-${TITLE_ID}_00-FHEROES200000000.pkg"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${OUT}"
printf 'ok       %s\n' "${PKG}"
(( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --host "${HOST}" \
  --name "fheroes2-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" || die "deploy failed"

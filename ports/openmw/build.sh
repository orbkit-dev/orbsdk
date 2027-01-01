#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build OpenMW, the engine for Morrowind, for the console that ORBSDK_TARGET names, from upstream's sources at the pinned
# commit. The game's data is not in it: a person copies it to the console, see doc-51. OPENMW_DIR names another checkout,
# which is built as it is.
#
#   ports/openmw/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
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
TITLE_ID="${TITLE_ID:-ORBS10004}"; TITLE="${TITLE:-OpenMW}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
usage() { sed -n '9p' "$0" >&2; exit 2; }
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

PORT="${ORBSDK_ROOT}/ports/openmw"; WORK="${ORBSDK_WORK}/openmw-${ORBSDK_TARGET}"
SRC="${OPENMW_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" openmw)" || exit $?
[[ -f ${SRC}/apps/openmw/main.cpp ]] || incomplete "no OpenMW in ${SRC}"
LIBRARIES="$("${PORT}/libraries.sh" "${SRC}" --jobs "${JOBS}")" || exit $?
# CMake remembers where it found each library, so other libraries need a new build directory too.
orbsdk_fresh_build_dir "${WORK}" "${SRC} $(cat "${LIBRARIES}/../.key")" || exit 4
printf 'target    %s\nsource    %s\nwork      %s\nlibraries %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${LIBRARIES}"

OPTIONS=()
for o in LAUNCHER WIZARD MWINIIMPORTER OPENCS ESSIMPORTER BSATOOL ESMTOOL NIFTEST NAVMESHTOOL BULLETOBJECTTOOL; do
  OPTIONS+=("-DBUILD_${o}=OFF")
done
for o in BULLET OSG MYGUI YAML_CPP; do OPTIONS+=("-D${o}_STATIC=ON"); done
# RUN_RESULT_VAR is the answer of a program that upstream's CMake wants to run: Lua takes another allocator.
cmake -G Ninja -S "${SRC}" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release -DORBIS_BUILD_PKG=ON \
  -DORBSDK_EXTRA_PREFIXES="${LIBRARIES}" -DCMAKE_PROJECT_OpenMW_INCLUDE="${PORT}/console.cmake" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DUNIX=ON "${OPTIONS[@]}" \
  -DOPENMW_USE_SYSTEM_RECASTNAVIGATION=ON -DOPENMW_DEPLOY_RUNTIME_DEPENDENCIES=OFF -DBoost_USE_STATIC_LIBS=ON \
  -DUSE_LUAJIT=OFF -DLUA_LIBRARY="${LIBRARIES}/lib/liblua.a" -DLUA_INCLUDE_DIR="${LIBRARIES}/include" \
  -DLUA_MATH_LIBRARY="${ORBSDK_SYSROOT}/usr/lib/libm.a" -DRUN_RESULT_VAR=0 \
  -DOMW_TITLE_ID="${TITLE_ID}" "-DOMW_TITLE=${TITLE}" \
  > "${WORK}/configure.log" 2>&1 || { grep -A6 'CMake Error' "${WORK}/configure.log" >&2; die "configure failed; see ${WORK}/configure.log"; }
cmake --build "${WORK}" --target openmw-console -j "${JOBS}" > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "build failed; see ${WORK}/make.log"; }

OUT="${WORK}/console"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  printf 'ok       %s\n' "${OUT}/${TITLE_ID}"
  (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
  exit 0
fi
PKG="${OUT}/IV0000-${TITLE_ID}_00-OPENMW0000000000.pkg"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${OUT}"
printf 'ok       %s\n' "${PKG}"
(( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --host "${HOST}" \
  --name "openmw-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" || die "deploy failed"

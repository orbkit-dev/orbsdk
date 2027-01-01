#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build RBDOOM-3-BFG, the engine of Doom 3 BFG Edition, for the console that ORBSDK_TARGET names, from upstream's sources
# at the pinned commit. The game's data is not in it: a person copies it to the console, see doc-52. DOOM3BFG_DIR names
# another checkout, which is built as it is.
#
#   ports/doom3bfg/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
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
TITLE_ID="${TITLE_ID:-ORBS10009}"; TITLE="${TITLE:-RBDOOM-3-BFG}"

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

PORT="${ORBSDK_ROOT}/ports/doom3bfg"; WORK="${ORBSDK_WORK}/doom3bfg-${ORBSDK_TARGET}"
SRC="${DOOM3BFG_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" doom3bfg)" || exit $?
[[ -f ${SRC}/neo/shaders/shaders.cfg ]] || incomplete "no RBDOOM-3-BFG in ${SRC}"
for p in orbis-mesa sdl2 openal-soft; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${p}" >/dev/null || incomplete "no current ${p}; run tools/orbis-portlib.sh build ${p}"
done
orbsdk_fresh_build_dir "${WORK}" "${SRC}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

# Two compilers that run on this computer: Microsoft's for the shaders, and Intel's for one library. nixpkgs' build of the
# second makes no x86 code on an ARM computer, so it is upstream's.
DXC="$(command -v dxc || true)"
if [[ -z ${DXC} ]]; then
  command -v nix >/dev/null || incomplete "neither dxc nor nix is on PATH"
  DXC="$(nix build --no-link --print-out-paths "${ORBSDK_NIXPKGS}#directx-shader-compiler" | head -1)/bin/dxc"
fi
[[ -x ${DXC} ]] || incomplete "no dxc at ${DXC}"
case "${ORBSDK_HOSTARCH}" in
  macos-arm64) ISPC=(macOS.arm64 efc5180095554628c01022507329ba7a2141c7ba97cf1bccc2df85dc47874e02) ;;
  linux-x64)   ISPC=(linux faf266bda2b702d68976ffd26bbd36c1ddba43424cc3c44f25b092cd1aa1f64a) ;;
  linux-arm64) ISPC=(linux.aarch64 ddb892a25ffb2f212a63c59540262556e50cc72b1b0c89bed7735d66da69626d) ;;
  *) incomplete "no ISPC for this computer" ;;
esac
ISPC_DIR="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" "ispc-1.32.0-${ISPC[0]}" \
  "https://github.com/ispc/ispc/releases/download/v1.32.0/ispc-v1.32.0-${ISPC[0]}.tar.gz" "${ISPC[1]}")" || exit $?
printf '#!/bin/sh\nexec "%s/bin/ispc" --target-os=linux "$@"\n' "${ISPC_DIR}" > "${WORK}/ispc"; chmod +x "${WORK}/ispc"

# What the package has beside the program: the engine's own files, and its shaders with the options of neo/shaders.
DATA="${WORK}/data/base"; rm -rf "${WORK:?}/data"; mkdir -p "${DATA}/renderprogs2"
cp -R "${SRC}/base/." "${DATA}/"; rm -rf "${DATA:?}/_tb" "${DATA}"/*.bat
{ cmake -G Ninja -S "${SRC}/neo/extern/ShaderMake" -B "${WORK}/shadermake" -DCMAKE_BUILD_TYPE=Release \
    -DSHADERMAKE_BIN_OUTPUT_PATH="${WORK}/shadermake/bin" && cmake --build "${WORK}/shadermake" -j "${JOBS}" \
  && "${WORK}/shadermake/bin/Release/ShaderMake" --config="${SRC}/neo/shaders/shaders.cfg" --out="${DATA}/renderprogs2/spirv" \
    --platform=SPIRV --binaryBlob --outputExt=.bin -I "${SRC}/neo/shaders" -D SPIRV --vulkanVersion=1.2 --shaderModel=6_0 -O3 --WX \
    --matrixRowMajor --tRegShift=0 --sRegShift=128 --bRegShift=256 --uRegShift=384 --compiler="${DXC}"
} > "${WORK}/shaders.log" 2>&1 || { tail -5 "${WORK}/shaders.log" >&2; die "the shaders do not compile; see ${WORK}/shaders.log"; }

cmake -G Ninja -S "${SRC}/neo" -B "${WORK}/build" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release -DORBIS_BUILD_PKG=ON -DUNIX=ON \
  -DCMAKE_PROJECT_RBDoom3BFG_INCLUDE="${PORT}/console.cmake" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DUSE_PRECOMPILED_HEADERS=OFF -DUSE_SYSTEM_ZLIB=OFF -DREPRODUCIBLE_BUILD=ON -DFFMPEG=OFF -DBINKDEC=ON \
  -DSHADERMAKE_FIND_COMPILERS=OFF -DDXC_SPIRV_PATH="${DXC}" -DISPC_EXECUTABLE="${WORK}/ispc" \
  -DD3_DATA="${DATA}" -DD3_TITLE_ID="${TITLE_ID}" "-DD3_TITLE=${TITLE}" \
  > "${WORK}/configure.log" 2>&1 || { grep -A6 'CMake Error' "${WORK}/configure.log" >&2; die "configure failed; see ${WORK}/configure.log"; }
cmake --build "${WORK}/build" --target RBDoom3BFG -j "${JOBS}" > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "build failed; see ${WORK}/make.log"; }

OUT="${WORK}/build/console"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  [[ -s ${OUT}/${TITLE_ID}/eboot.bin ]] || die "no application folder for ${TITLE_ID} in ${OUT}"
  printf 'ok       %s\n' "${OUT}/${TITLE_ID}"
  (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
  exit 0
fi
PKG="${OUT}/IV0000-${TITLE_ID}_00-RBDOOM3BFG000000.pkg"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${OUT}"
printf 'ok       %s\n' "${PKG}"
(( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --host "${HOST}" \
  --name "doom3bfg-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" || die "deploy failed"

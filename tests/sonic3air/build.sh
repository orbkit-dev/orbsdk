#!/usr/bin/env bash
# Build Sonic 3 A.I.R. on orbsdk with cmake/orbsdk.cmake and the SDL2 portlib. ORB-42.2.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/sonic3air/build.sh [--deploy] [--tag <text>] [--data <dir>] [--with-remaster]
#                            [--remaster-bin <file>] [--no-pkg] [--jobs N]
#
# Title SAIR00002 beside the ps4-support build's SAIR00001. The package carries release data from
# make-host-data.sh (enginedata.bin, gamedata.bin, audiodata.bin, metadata.json, scripts.bin): --data,
# else ~/.cache/sonic3air-hostdata-out, which is what the ps4-support build packages. Without it the
# repository's unpacked scripts are packaged and compiled on the console, which fails there with
# "Invalid number '.'". The ROM is never packaged (check-pkg-no-rom.sh).
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
# shellcheck source=../../scripts/stale-build.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/stale-build.sh"

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0; TAG=""; DATA_DIR=""; REMASTER=OFF; REMASTER_BIN=""; BUILD_PKG=ON
TITLE_ID="${TITLE_ID:-SAIR00002}"; TITLE="${TITLE:-Sonic 3 A.I.R. orbsdk}"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag) shift; TAG="${1:?--tag needs text}" ;;
    --data) shift; DATA_DIR="$(cd "${1:?}" && pwd)" ;;
    --with-remaster) REMASTER=ON ;;
    --remaster-bin) shift; REMASTER=ON; REMASTER_BIN="$(cd "$(dirname "${1:?}")" && pwd)/$(basename "$1")" ;;
    --no-pkg) BUILD_PKG=OFF ;;
    --jobs) shift; JOBS="${1:?}" ;;
    -h|--help) sed -n '6,7p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

SRC="${ORBSDK_SONIC3AIR}/Oxygen/sonic3air/build/_ps4"
WORK="${ORBSDK_WORK}/sonic3air-ps4-orbsdk"
# A cache configured against another sysroot answers questions about the C library that are no longer
# true (scripts/stale-build.sh).
orbsdk_fresh_build_dir "${WORK}" || exit 4
[[ -f ${SRC}/CMakeLists.txt ]] || incomplete "no sonic3air at ${ORBSDK_SONIC3AIR}"
grep -q 'runtime/ps4-app' "${SRC}/CMakeLists.txt" \
  || incomplete "${ORBSDK_SONIC3AIR} is not on its orbsdk branch (git -C ${ORBSDK_SONIC3AIR} switch orbsdk)"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check sdl2 >/dev/null \
  || incomplete "no current SDL2 portlib; run tools/orbis-portlib.sh build sdl2"
if [[ -z ${DATA_DIR} ]]; then
  [[ -f ${ORBSDK_WORK}/sonic3air-hostdata-out/scripts.bin ]] \
    || incomplete "no release data; pass --data <dir> (Oxygen/sonic3air/build/_ps4/make-host-data.sh --out <dir>)"
  DATA_DIR="${ORBSDK_WORK}/sonic3air-hostdata-out"
fi
if [[ ${REMASTER} == ON && -n ${DATA_DIR} && -z ${REMASTER_BIN} ]]; then
  [[ -f ${DATA_DIR}/audioremaster.bin ]] && REMASTER_BIN="${DATA_DIR}/audioremaster.bin"
fi
printf 'title    %s\nwork     %s\ndata     %s\n' "${TITLE_ID}" "${WORK}" "${DATA_DIR}"

# A cache from before orbis-clang (ORB-13), or from another SDK root, keeps that compiler.
if [[ -f ${WORK}/CMakeCache.txt ]] && ! grep -qsF "\"${ORBSDK_BIN}/orbis-clang++\"" "${WORK}"/CMakeFiles/*/CMakeCXXCompiler.cmake; then
  printf 'cache    from before orbis-clang; removing CMakeCache.txt\n'
  rm -rf "${WORK}/CMakeCache.txt" "${WORK}/CMakeFiles"
fi
cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${SRC}" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DORBIS_BUILD_PKG="${BUILD_PKG}" \
  -DPS4_TITLE_ID="${TITLE_ID}" "-DPS4_TITLE=${TITLE}" \
  -DPS4_DATA_DIR="${DATA_DIR}" \
  -DPS4_PKG_REMASTERED_AUDIO="${REMASTER}" -DPS4_REMASTER_BIN="${REMASTER_BIN}" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 >"${WORK}.configure.log" 2>&1 \
  || { tail -20 "${WORK}.configure.log" >&2; die "configure failed"; }
grep -q -- "--sysroot=${ORBSDK_SYSROOT}" "${WORK}/build.ninja" "${WORK}/CMakeFiles/rules.ninja" || die "the build does not use the sysroot"
! grep -qE '/orbis-porting-kit|/orbis-compat' "${WORK}/build.ninja" "${WORK}/CMakeFiles/rules.ninja" || die "the build names orbis-porting-kit or orbis-compat"
TARGET=Sonic3AIR; [[ ${BUILD_PKG} == ON ]] && TARGET=Sonic3AIR_pkg
cmake --build "${WORK}" --target "${TARGET}" -j "${JOBS}" || die "build failed"

ELF="${WORK}/sonic3air/Sonic3AIR.elf"
[[ -s ${ELF} ]] || die "no ${ELF}"
# The C++ runtime is orbsdk's static libc++ 22, not the SDK's.
! "${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${ELF}" | grep -q '_ZNSt3__1' || die "std:: symbols are undefined in the executable"
printf 'ok       %s (%s)\n' "${ELF}" "$(du -h "${ELF}" | cut -f1)"
[[ ${BUILD_PKG} == ON ]] || exit 0
PKG="$(ls -1 "${WORK}"/sonic3air/IV0000-"${TITLE_ID}"_00-*.pkg 2>/dev/null | head -1)"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${WORK}/sonic3air"
printf 'ok       %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "sonic3air-${TITLE_ID}-${TAG_SLUG}" --host "${ORBSDK_CONSOLE}" || die "deploy failed"

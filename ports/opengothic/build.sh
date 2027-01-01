#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build OpenGothic for the console that ORBSDK_TARGET names. The sources are upstream's at the pinned commit with the
# patches beside this script; what a console needs is in console.cmake. OPENGOTHIC_DIR names another checkout, which is
# built as it is.
#
#   ports/opengothic/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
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
TITLE_ID="${TITLE_ID:-ORBS10002}"; TITLE="${TITLE:-OpenGothic}"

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

PORT="${ORBSDK_ROOT}/ports/opengothic"; WORK="${ORBSDK_WORK}/opengothic-${ORBSDK_TARGET}"
SRC="${OPENGOTHIC_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" opengothic)" || exit $?
[[ -f ${SRC}/lib/Tempest/Engine/CMakeLists.txt && -f ${SRC}/lib/ZenKit/CMakeLists.txt ]] \
  || incomplete "the submodules are not there: git -C ${SRC} submodule update --init --recursive"
"${ORBSDK_ROOT}/scripts/fetch-x11.sh" >/dev/null || exit $?
for lib in orbis-mesa sdl2; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${lib}" >/dev/null \
    || incomplete "no current ${lib}; run tools/orbis-portlib.sh build ${lib}"
done
orbsdk_fresh_build_dir "${WORK}" "${SRC}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

cmake -G Ninja -S "${SRC}" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PROJECT_OpenGothic_INCLUDE="${PORT}/console.cmake" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DORBIS_BUILD_PKG=ON \
  -DOG_TITLE_ID="${TITLE_ID}" "-DOG_TITLE=${TITLE}" || die "configure failed"
cmake --build "${WORK}" --target Gothic2Notr -j "${JOBS}" || die "build failed"

# The pinned compiler built everything that is in the executable, prebuilt libraries too, and the C++ runtime is in it.
OUT="${WORK}/opengothic"; ELF="${OUT}/Gothic2Notr.elf"
[[ -s ${ELF} && -s ${OUT}/eboot.bin ]] || die "no executable in ${OUT}"
WANT="clang version $(awk -F': *' '/^version:/{print $2; exit}' "${ORBSDK_ROOT}/llvm.lock")"
IDS="$(strings -a "${ELF}" | grep -oE 'clang version [0-9]+\.[0-9]+\.[0-9]+' | sort -u)"
[[ ${IDS} == "${WANT}" ]] || die "compilers in the executable: ${IDS//$'\n'/, }; expected only ${WANT}"
UNDEFINED="$("${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${ELF}")"
[[ ${UNDEFINED} != *_ZNSt3__1* ]] || die "the C++ runtime is not in the executable"
printf 'ok       %s\n' "${OUT}/eboot.bin"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  [[ -s ${OUT}/${TITLE_ID}/sce_sys/param.json ]] || die "no folder for ${TITLE_ID} in ${OUT}"
  printf 'ok       %s\n' "${OUT}/${TITLE_ID}"
  (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
  exit 0
fi

PKG="$(find "${OUT}" -maxdepth 1 -name "IV0000-${TITLE_ID}_00-*.pkg" -newer "${ELF}" | head -1)"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${OUT}"
printf 'ok       %s\n' "${PKG}"
(( DEPLOY )) || exit 0
SLUG="$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')"
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "opengothic-${TITLE_ID}-${SLUG}" --host "${HOST}" || die "deploy failed"

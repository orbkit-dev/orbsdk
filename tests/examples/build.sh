#!/usr/bin/env bash
# Build examples/hello and examples/triangle and package them. ORB-4 criterion 3, ORB-41.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# Built with cmake/orbsdk.cmake on the assembled sysroot (ORB-11), with orbsdk's Mesa. Titles ORBS00008
# (hello) and ORBS00009 (triangle), set in their CMakeLists, beside the smoke test's ORBS00007.
# Output in ~/.cache/orbsdk-examples.
# ORBSDK_TARGET=prospero builds the triangle alone, as an eboot.bin for an installed title (doc-29).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
# shellcheck source=../../scripts/stale-build.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/stale-build.sh"

DEPLOY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag) shift; TAG="${1:?--tag needs text}" ;;
    --host) shift; HOST="${1:?}" ;;
    -h|--help) printf 'usage: build.sh [--deploy] [--host <ip>]\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

WORK="${ORBSDK_WORK}/orbsdk-examples"

[[ -d ${ORBSDK_ROOT}/examples/hello ]]     || incomplete "no examples at ${ORBSDK_ROOT}/examples"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check orbis-mesa >/dev/null \
  || incomplete "no current Mesa portlib; run tools/orbis-portlib.sh build orbis-mesa"

mkdir -p "${WORK}"

# The console file must say which build it is. deploy.sh appends the date, so what lands is
# <what>-<title-id>-<tag>-<HHMM>-<YYYYMMDD>.pkg. See doc-4.
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
build() {
  local name="$1" title_id="$2"; shift 2
  local b="${WORK}/${name}"
  # Fresh each time: a CMake cache keeps the link flags of the toolchain it was configured with.
  rm -rf "${b}"
  orbsdk_fresh_build_dir "${b}" || exit 4
  cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${ORBSDK_ROOT}/examples/${name}" -B "${b}" \
    -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" \
    ${ORBSDK_BUILD_DATE:+"-DPS4_APP_BUILD_DATE_STICKY=${ORBSDK_BUILD_DATE}"} \
    -DCMAKE_BUILD_TYPE=Release "$@" >"${b}.configure.log" 2>&1 \
    || { tail -20 "${b}.configure.log" >&2; die "${name}: configure failed"; }
  ninja -C "${b}" >"${b}.build.log" 2>&1 || { tail -20 "${b}.build.log" >&2; die "${name}: build failed"; }
  grep -q 'orbis-tls.ld' "${b}/build.ninja" && die "${name}: the link still names orbis-tls.ld"
  # ORB-13: the flags and the link are orbis-clang's config file, not the build's.
  grep -q "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${b}/CMakeFiles/rules.ninja" || die "${name}: the build does not compile with ${ORBSDK_TARGET}-clang"
  # ORB-11: headers and libraries come from the sysroot alone.
  grep -qE -- '-isysroot|-I[^ ]*(openorbis|orbis-compat)/include|-isystem [^ ]*(openorbis|orbis-compat)' "${b}/build.ninja" "${b}/CMakeFiles/rules.ninja" && die "${name}: the build still adds SDK or overlay include paths by hand"
  grep -q -- "--sysroot=${ORBSDK_SYSROOT}" "${b}/build.ninja" "${b}/CMakeFiles/rules.ninja" || die "${name}: the build does not use the assembled sysroot"
  # ORB-41: the build names nothing in the kit or the overlay.
  grep -qE '/orbis-porting-kit|/orbis-compat' "${b}/build.ninja" "${b}/CMakeFiles/rules.ninja" && die "${name}: the build names orbis-porting-kit or orbis-compat"
  if [[ ${ORBSDK_TARGET} == prospero ]]; then
    [[ -s ${b}/eboot.bin ]] || die "${name}: no ${b}/eboot.bin"
    printf 'ok       %s %s\n' "${name}" "${b}/eboot.bin"
    return
  fi
  local pkg="${b}/IV0000-${title_id}_00-${title_id}0000000.pkg"   # orbis_create_pkg's output
  [[ -s ${pkg} ]] || die "${name}: no ${pkg}"
  printf 'ok       %s %s\n' "${name}" "${pkg}"
  if (( DEPLOY )); then
    "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${pkg}" --name "orbsdk-${name}-${title_id}-${TAG_SLUG}" --host "${HOST:-${ORBSDK_CONSOLE}}" || die "${name}: deploy failed"
  fi
}

if [[ ${ORBSDK_TARGET} == prospero ]]; then
  (( ! DEPLOY )) || die "--deploy is for the PlayStation 4; doc-29 says how a PlayStation 5 title gets its eboot.bin"
  build triangle ORBS00009
  exit 0
fi
build hello    ORBS00008
build triangle ORBS00009

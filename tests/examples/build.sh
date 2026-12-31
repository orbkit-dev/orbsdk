#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the examples with cmake/orbsdk.cmake, as a project outside this repository would: a package each on the
# PlayStation 4, a title's folder each on the PlayStation 5. The titles are in their CMakeLists.txt.
#
#   tests/examples/build.sh [--deploy --host <address>] [--tag <text>]
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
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
    -h|--help) orbsdk_usage "$0"; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

WORK="${ORBSDK_WORK}/orbsdk-examples"

[[ -d ${ORBSDK_ROOT}/examples/hello ]]     || incomplete "no examples at ${ORBSDK_ROOT}/examples"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
for p in orbis-mesa sdl2; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${p}" >/dev/null || incomplete "no current ${p}; run tools/orbis-portlib.sh build ${p}"
done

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
  grep -q "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${b}/CMakeFiles/rules.ninja" || die "${name}: the build does not compile with ${ORBSDK_TARGET}-clang"
  if [[ ${ORBSDK_TARGET} == prospero ]]; then
    [[ -s ${b}/${title_id}/eboot.bin ]] || die "${name}: no ${b}/${title_id}/eboot.bin"
    printf 'ok       %s %s\n' "${name}" "${b}/${title_id}"
    (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${b}/${title_id}" --host "${HOST:-${ORBSDK_CONSOLE}}" || die "${name}: deploy failed"
    return
  fi
  local pkg="${b}/IV0000-${title_id}_00-${title_id}0000000.pkg"   # orbis_create_app's output
  [[ -s ${pkg} ]] || die "${name}: no ${pkg}"
  printf 'ok       %s %s\n' "${name}" "${pkg}"
  if (( DEPLOY )); then
    "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${pkg}" --name "orbsdk-${name}-${title_id}-${TAG_SLUG}" --host "${HOST:-${ORBSDK_CONSOLE}}" || die "${name}: deploy failed"
  fi
}

build hello    ORBS00008
build triangle ORBS00009
build sdl2     ORBS00032

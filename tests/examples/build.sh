#!/usr/bin/env bash
# Build the kit's hello and triangle examples on orbsdk and package them. ORB-4 criterion 3.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# Narrow ABI, built with cmake/orbsdk.cmake on the assembled sysroot (ORB-11), with orbsdk's Mesa. Titles ORBS00008 (hello) and ORBS00009
# (triangle), beside the smoke test's ORBS00007. Output in ~/.cache/orbsdk-examples-narrow.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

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

ABI=narrow
MESA_BUILD="${ORBIS_MESA_BUILD:-$(orbsdk_mesa_build narrow)}"
WORK="${ORBSDK_WORK}/orbsdk-examples-${ABI}"
MAKEPKG="${ORBSDK_KIT}/scripts/ps4/make-pkg.sh"

[[ -d ${ORBSDK_KIT}/examples/hello ]]          || incomplete "no kit examples at ${ORBSDK_KIT}/examples"
[[ -f $(orbsdk_sysroot "${ABI}")/.orbsdk-${ABI} ]] || incomplete "no ${ABI} sysroot; run scripts/build-sysroot.sh --abi ${ABI}"
[[ -f ${MESA_BUILD}/.orbsdk-narrow ]]   || incomplete "no narrow Mesa at ${MESA_BUILD}; run tests/mesa/build.sh --abi narrow"
[[ -x ${MAKEPKG} ]]                     || incomplete "no make-pkg.sh at ${MAKEPKG}"

mkdir -p "${WORK}"

# The console file must say which build it is: <what>-<tag>-<HHMM>-<date>.pkg. See doc-4.
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
build() {
  local name="$1" title_id="$2" title="$3"; shift 3
  local b="${WORK}/${name}"
  cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${ORBSDK_KIT}/examples/${name}" -B "${b}" \
    -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" \
    -DORBSDK_ABI="${ABI}" -DORBIS_KIT_DIR="${ORBSDK_KIT}" -DORBIS_COMPAT_DIR="${ORBSDK_COMPAT}" \
    -DCMAKE_BUILD_TYPE=Release "$@" >"${b}.configure.log" 2>&1 \
    || { tail -20 "${b}.configure.log" >&2; die "${name}: configure failed"; }
  ninja -C "${b}" >"${b}.build.log" 2>&1 || { tail -20 "${b}.build.log" >&2; die "${name}: build failed"; }
  grep -q 'orbis-tls.ld' "${b}/build.ninja" && die "${name}: the link still names orbis-tls.ld"
  grep -q 'ldscripts/orbis.ld' "${b}/build.ninja" || die "${name}: the link does not name orbsdk's orbis.ld"
  # ORB-11: headers and libraries come from the sysroot alone.
  cat "${b}/build.ninja" "${b}/CMakeFiles/rules.ninja" | grep -qE -- '-isysroot|-I[^ ]*(openorbis|orbis-compat)/include|-isystem [^ ]*(openorbis|orbis-compat)' && die "${name}: the build still adds SDK or overlay include paths by hand"
  cat "${b}/build.ninja" "${b}/CMakeFiles/rules.ninja" | grep -q -- "--sysroot=$(orbsdk_sysroot "${ABI}")" || die "${name}: the build does not use the assembled sysroot"
  local eboot="${b}/eboot.bin"   # where ps4_create_eboot writes it; make-pkg stages its own copy below
  [[ -s ${eboot} ]] || die "${name}: no ${eboot}"
  local line; line="$("${MAKEPKG}" --eboot "${eboot}" --out-dir "${b}" --title-id "${title_id}" --title "${title}" | grep '^pkg: ')" \
    || die "${name}: make-pkg failed"
  local pkg; pkg="$(sed -n 's/^pkg: \(.*\) (.*)$/\1/p' <<<"${line}")"
  [[ -s ${pkg} ]] || die "${name}: make-pkg reported no usable package"
  printf 'ok       %s %s\n' "${name}" "${pkg}"
  if (( DEPLOY )); then
    "${ORBSDK_KIT}/scripts/ps4/deploy.sh" --pkg "${pkg}" --name "orbsdk-${name}-${title_id}-${TAG_SLUG}" --host "${ORBSDK_CONSOLE}" || die "${name}: deploy failed"
  fi
}

build hello    ORBS00008 "orbsdk hello"
build triangle ORBS00009 "orbsdk triangle" -DORBIS_MESA_SRC="${ORBSDK_MESA_SRC}" -DORBIS_MESA_BUILD="${MESA_BUILD}"

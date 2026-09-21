#!/usr/bin/env bash
# Build the kit's hello and triangle examples on orbsdk and package them. ORB-4 criterion 3.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# Narrow ABI, orbsdk's runtimes, linker script and Mesa. Titles ORBS00008 (hello) and ORBS00009
# (triangle), beside the smoke test's ORBS00007. Output in ~/.cache/orbsdk-examples-narrow.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
PORTS="$(cd "${ROOT}/.." && pwd)"

DEPLOY=0
HOST="${ORBIS_CONSOLE:-192.168.50.231}"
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
KIT="${ORBIS_KIT_DIR:-${PORTS}/orbis-porting-kit}"
COMPAT="${ORBIS_COMPAT_DIR:-${PORTS}/orbis-compat}"
MESA="${ORBIS_MESA_SRC:-${PORTS}/mesa-ps4}"
MESA_BUILD="${ORBIS_MESA_BUILD:-${HOME}/.cache/orbsdk-mesa-narrow/build}"
WORK="${HOME}/.cache/orbsdk-examples-${ABI}"
MAKEPKG="${KIT}/scripts/ps4/make-pkg.sh"

[[ -d ${KIT}/examples/hello ]]          || incomplete "no kit examples at ${KIT}/examples"
[[ -f ${MESA_BUILD}/.orbsdk-narrow ]]   || incomplete "no narrow Mesa at ${MESA_BUILD}; run tests/mesa/build.sh --abi narrow"
[[ -x ${MAKEPKG} ]]                     || incomplete "no make-pkg.sh at ${MAKEPKG}"

# try_compile re-reads the toolchain file without our -D, so it takes these from the environment.
export ORBSDK_ABI="${ABI}" ORBIS_KIT_DIR="${KIT}" ORBIS_COMPAT_DIR="${COMPAT}"
mkdir -p "${WORK}"

# The console file must say which build it is: <what>-<tag>-<HHMM>-<date>.pkg. See doc-4.
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
build() {
  local name="$1" title_id="$2" title="$3"; shift 3
  local b="${WORK}/${name}"
  cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${KIT}/examples/${name}" -B "${b}" \
    -DCMAKE_TOOLCHAIN_FILE="${ROOT}/cmake/orbsdk-runtimes.cmake" \
    -DORBSDK_ABI="${ABI}" -DORBIS_KIT_DIR="${KIT}" -DORBIS_COMPAT_DIR="${COMPAT}" \
    -DCMAKE_BUILD_TYPE=Release "$@" >"${b}.configure.log" 2>&1 \
    || { tail -20 "${b}.configure.log" >&2; die "${name}: configure failed"; }
  ninja -C "${b}" >"${b}.build.log" 2>&1 || { tail -20 "${b}.build.log" >&2; die "${name}: build failed"; }
  grep -q 'orbis-tls.ld' "${b}/build.ninja" && die "${name}: the link still names orbis-tls.ld"
  grep -q 'sysroot/ldscripts/orbis.ld' "${b}/build.ninja" || die "${name}: the link does not name orbsdk's orbis.ld"
  local eboot="${b}/eboot.bin"   # where ps4_create_eboot writes it; make-pkg stages its own copy below
  [[ -s ${eboot} ]] || die "${name}: no ${eboot}"
  local line; line="$("${MAKEPKG}" --eboot "${eboot}" --out-dir "${b}" --title-id "${title_id}" --title "${title}" | grep '^pkg: ')" \
    || die "${name}: make-pkg failed"
  local pkg; pkg="$(sed -n 's/^pkg: \(.*\) (.*)$/\1/p' <<<"${line}")"
  [[ -s ${pkg} ]] || die "${name}: make-pkg reported no usable package"
  printf 'ok       %s %s\n' "${name}" "${pkg}"
  if (( DEPLOY )); then
    "${KIT}/scripts/ps4/deploy.sh" --pkg "${pkg}" --name "orbsdk-${name}-${title_id}-${TAG_SLUG}" --host "${HOST}" || die "${name}: deploy failed"
  fi
}

build hello    ORBS00008 "orbsdk hello"
build triangle ORBS00009 "orbsdk triangle" -DORBIS_MESA_SRC="${MESA}" -DORBIS_MESA_BUILD="${MESA_BUILD}"

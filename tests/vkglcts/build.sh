#!/usr/bin/env bash
# Build deqp-vk (VK-GL-CTS) on orbsdk with cmake/orbsdk.cmake and the Mesa portlib. ORB-42.4.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/vkglcts/build.sh [--deploy] [--tag <text>] [--cases <file>] [--jobs N]
#
# Title TMPS10024 beside the ps4-support build's TMPS10022. deqp-vk has no command line on the
# console: it reads /data/deqp-args.txt and /data/deqp-env.txt, and the args name the case list
# (/data/deqp-cases.txt) and the results file (/data/deqp-results.qpa). --deploy uploads the
# checkout's targets/orbis/deqp-args.txt and deqp-env.txt with the case list, by default
# targets/orbis/cases-smoke.txt.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
# shellcheck source=../../scripts/stale-build.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/stale-build.sh"

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0; TAG=""; CASES=""
TITLE_ID="${TITLE_ID:-TMPS10024}"; TITLE="${TITLE:-Vulkan CTS orbsdk}"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag) shift; TAG="${1:?--tag needs text}" ;;
    --cases) shift; CASES="$(cd "$(dirname "${1:?}")" && pwd)/$(basename "$1")" ;;
    --jobs) shift; JOBS="${1:?}" ;;
    -h|--help) sed -n '6p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

SRC="${ORBSDK_VKGLCTS}"
WORK="${ORBSDK_WORK}/vkglcts-orbsdk"
# A cache configured against another sysroot answers questions about the C library that are no longer
# true (scripts/stale-build.sh).
orbsdk_fresh_build_dir "${WORK}" || exit 4
[[ -f ${SRC}/targets/orbis/orbis.cmake ]] || incomplete "no VK-GL-CTS at ${SRC}"
grep -q 'ps4-vkloader' "${SRC}/targets/orbis/orbis.cmake" \
  || incomplete "${SRC} is not on its orbsdk branch (git -C ${SRC} switch orbsdk)"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check orbis-mesa >/dev/null \
  || incomplete "no current orbis-mesa portlib; run tools/orbis-portlib.sh build orbis-mesa"
[[ -z ${CASES} ]] && CASES="${SRC}/targets/orbis/cases-smoke.txt"
printf 'title    %s\nsource   %s (%s)\nwork     %s\n' "${TITLE_ID}" "${SRC}" "$(git -C "${SRC}" describe --always --dirty)" "${WORK}"

# A cache from before orbis-clang (ORB-13), or from another SDK root, keeps that compiler.
if [[ -f ${WORK}/CMakeCache.txt ]] && ! grep -qsF "\"${ORBSDK_BIN}/orbis-clang++\"" "${WORK}"/CMakeFiles/*/CMakeCXXCompiler.cmake; then
  printf 'cache    from before orbis-clang; removing CMakeCache.txt\n'
  rm -rf "${WORK}/CMakeCache.txt" "${WORK}/CMakeFiles"
fi
cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${SRC}" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" \
  -DCMAKE_BUILD_TYPE=Release -DDEQP_TARGET=orbis -DDE_OS=DE_OS_UNIX >"${WORK}.configure.log" 2>&1 \
  || { tail -20 "${WORK}.configure.log" >&2; die "configure failed; see ${WORK}.configure.log"; }
grep -q -- "--sysroot=${ORBSDK_SYSROOT}" "${WORK}/build.ninja" "${WORK}/CMakeFiles/rules.ninja" || die "the build does not use the sysroot"
! grep -qE '/orbis-porting-kit|/orbis-compat' "${WORK}/CMakeCache.txt" "${WORK}/build.ninja" || die "the build names orbis-porting-kit or orbis-compat"
ninja -C "${WORK}" -j "${JOBS}" deqp-vk > "${WORK}.build.log" 2>&1 \
  || { grep -E 'error|FAILED' "${WORK}.build.log" | head -20 >&2; die "build failed; see ${WORK}.build.log"; }

VK="${WORK}/external/vulkancts/modules/vulkan"
ELF="${VK}/deqp-vk"
[[ -s ${ELF} ]] || die "no ${ELF}"
# Captured, not piped: grep -q closing a pipe from llvm-nm fails the pipeline under pipefail.
syms="$("${ORBSDK_LLVM_BIN}/llvm-nm" "${ELF}")"
! grep -q ' U _ZNSt3__1' <<<"${syms}" || die "std:: symbols are undefined in the executable"
grep -q ' D sceLibcHeapSize$' <<<"${syms}" || die "deqp-vk does not export sceLibcHeapSize; its static initialisers will exhaust the heap"
printf 'ok       %s (%s)\n' "${ELF}" "$(du -h "${ELF}" | cut -f1)"

FSELF="${ORBSDK_BIN}/orbis-create-fself"   # create-fself on the sysroot's import stubs (ORB-12)
[[ -x ${FSELF} ]] || incomplete "no ${FSELF}; run scripts/build-sysroot.sh"
PKGDIR="${WORK}/pkg"; rm -rf "${PKGDIR}"; mkdir -p "${PKGDIR}"
( cd "${PKGDIR}" && "${FSELF}" -in="${ELF}" -out=deqp-vk.oelf \
    --eboot eboot.bin --paid 0x3800000000000011 >/dev/null ) || die "create-fself failed"
"${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${PKGDIR}/eboot.bin" --out-dir "${PKGDIR}" \
  --title-id "${TITLE_ID}" --title "${TITLE}" >"${PKGDIR}/make-pkg.log" 2>&1 || { tail -5 "${PKGDIR}/make-pkg.log" >&2; die "make-pkg failed"; }
PKG="$(ls -1 "${PKGDIR}"/IV0000-"${TITLE_ID}"_00-*.pkg 2>/dev/null | head -1)"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID}"
printf 'ok       %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "vkglcts-${TITLE_ID}-${TAG_SLUG}" --host "${ORBSDK_CONSOLE}" \
  --also "${SRC}/targets/orbis/deqp-args.txt:/data/deqp-args.txt" \
  --also "${SRC}/targets/orbis/deqp-env.txt:/data/deqp-env.txt" \
  --also "${CASES}:/data/deqp-cases.txt" || die "deploy failed"

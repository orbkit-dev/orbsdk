#!/usr/bin/env bash
# Build the RetroArch frontend on orbsdk with its Makefile.orbis, Mesa from the portlibs. ORB-42.3.2.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/retroarch/build.sh [--deploy] [--tag <text>] [--gles] [--clean] [--jobs N]
#
# Title RTRO00001 beside the ps4-support build's RTRV00001. The release configuration: Vulkan and
# desktop GL over zink, cores loaded as .prx modules (HAVE_DYNAMIC=1). --gles builds the OpenGL ES
# flavour instead. The build is in the checkout, like upstream's console Makefiles; Makefile.orbis
# rebuilds every object when its flags change.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0; TAG=""; GL=(HAVE_OPENGL_CORE=1 HAVE_OPENGLES=0); FLAVOUR=vk-glcore; CLEAN=0
TITLE_ID="${TITLE_ID:-RTRO00001}"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag) shift; TAG="${1:?--tag needs text}" ;;
    --gles) GL=(HAVE_OPENGL_CORE=0 HAVE_OPENGLES=1); FLAVOUR=vk-gles ;;
    --clean) CLEAN=1 ;;
    --jobs) shift; JOBS="${1:?}" ;;
    -h|--help) sed -n '6p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

SRC="${ORBSDK_RETROARCH}"
[[ -f ${SRC}/Makefile.orbis ]] || incomplete "no RetroArch at ${SRC}"
grep -q 'ORBSDK_ROOT' "${SRC}/Makefile.orbis" \
  || incomplete "${SRC} is not on its orbsdk branch (git -C ${SRC} switch orbsdk)"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check orbis-mesa >/dev/null \
  || incomplete "no current orbis-mesa portlib; run tools/orbis-portlib.sh build orbis-mesa"

LOG="${ORBSDK_WORK}/retroarch-orbsdk"; mkdir -p "${LOG}"
WHY="${LOG}/why-extract.txt"; rm -f "${WHY}"
MAKE=(make -C "${SRC}" -f Makefile.orbis ORBSDK_ROOT="${ORBSDK_ROOT}" ORBSDK_SYSROOT="${ORBSDK_SYSROOT}"
      ORBSDK_PORTLIBS="${ORBSDK_PORTLIBS}" ORBSDK_BIN="${ORBSDK_BIN}" ORBSDK_SDK="${ORBSDK_SDK}"
      HAVE_VULKAN=1 "${GL[@]}" HAVE_STATIC_DUMMY=0 HAVE_DYNAMIC=1 PS4_TITLE_ID="${TITLE_ID}")
printf 'title    %s (%s)\nsource   %s (%s)\n' "${TITLE_ID}" "${FLAVOUR}" "${SRC}" "$(git -C "${SRC}" describe --always --dirty)"

"${MAKE[@]}" info > "${LOG}/info.txt" 2>&1 || { tail -20 "${LOG}/info.txt" >&2; die "Makefile.orbis does not parse"; }
# ORB-15: the target and the link are orbis-clang's config file, not the Makefile's.
grep -q "^CC: *${ORBSDK_BIN}/orbis-clang$" "${LOG}/info.txt" || die "the build does not compile with orbis-clang"
! grep -qE -- '--target=|--sysroot=' "${LOG}/info.txt" || die "Makefile.orbis still spells out the target"
! grep -qE '/orbis-porting-kit|/orbis-compat' "${LOG}/info.txt" || die "the build names orbis-porting-kit or orbis-compat"
(( CLEAN )) && "${MAKE[@]}" clean >/dev/null
# The link is redone every time, so the why-extract list is always this link's.
rm -f "${SRC}/retroarch_orbis.elf"
"${MAKE[@]}" -j "${JOBS}" ORBSDK_LINK_EXTRA="-Wl,--why-extract=${WHY}" pkg > "${LOG}/build.log" 2>&1 \
  || { grep -E 'error|Error' "${LOG}/build.log" | head -20 >&2; die "build failed; see ${LOG}/build.log"; }

ELF="${SRC}/retroarch_orbis.elf"
[[ -s ${ELF} ]] || die "no ${ELF}"
! "${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${ELF}" | grep -q '_ZNSt3__1' || die "std:: symbols are undefined in the executable"
"${ORBSDK_ROOT}/tools/check-wchar-link.sh" "${WHY}" >/dev/null || die "a 16-bit wchar_t libc.a member was linked; see ${WHY}"
printf 'ok       %s (%s)\n' "${ELF}" "$(du -h "${ELF}" | cut -f1)"
PKG="$(ls -1 "${SRC}"/IV0000-"${TITLE_ID}"_00-*.pkg 2>/dev/null | head -1)"
[[ -s ${PKG} && ${PKG} -nt ${ELF} ]] || die "no package for ${TITLE_ID} newer than the executable"
printf 'ok       %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "retroarch-${FLAVOUR}-${TITLE_ID}-${TAG_SLUG}" --host "${ORBSDK_CONSOLE}" || die "deploy failed"

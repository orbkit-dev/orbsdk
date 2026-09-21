#!/usr/bin/env bash
# Build the kit's runtime library (orbis-porting-kit/runtime) against orbsdk's headers. ORB-34.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# Built with cmake/orbsdk.cmake on the sysroot, and installed into it. The kit's own build (runtime/build.sh) compiles against the SDK headers, whose signal numbers are
# Linux's, so its crash handler lands on 7 instead of SIGBUS 10. The source names the signals, so a
# rebuild against sysroot/headers/signal.h is the whole fix. Output goes to
# ~/.cache/orbsdk-kit-runtime-<abi>; the kit tree is not touched. tests/opengothic/build.sh links it.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

ABI="${ORBSDK_ABI:-narrow}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --abi) shift; ABI="${1:?}" ;;
    -h|--help) printf 'usage: build.sh [--abi narrow|wide]\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
[[ ${ABI} == narrow || ${ABI} == wide ]] || { printf 'bad --abi: %s\n' "${ABI}" >&2; exit 2; }

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

WORK="${ORBSDK_WORK}/orbsdk-kit-runtime-${ABI}"

[[ -f ${ORBSDK_KIT}/runtime/CMakeLists.txt ]] || incomplete "no kit runtime at ${ORBSDK_KIT}/runtime"
[[ -f $(orbsdk_sysroot "${ABI}")/.orbsdk-${ABI} ]] || incomplete "no ${ABI} sysroot; run scripts/build-sysroot.sh --abi ${ABI}"
[[ -s $(orbsdk_prefix "${ABI}")/lib/liborbsdk-signal.a ]] || incomplete "no ${ABI} runtimes; run scripts/build-runtimes.sh --abi ${ABI}"

cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${ORBSDK_KIT}/runtime" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" \
  -DORBSDK_ABI="${ABI}" -DORBIS_KIT_DIR="${ORBSDK_KIT}" -DORBIS_COMPAT_DIR="${ORBSDK_COMPAT}" \
  -DCMAKE_BUILD_TYPE=Release >/dev/null || die "configure failed"
ninja -C "${WORK}" >/dev/null || die "build failed"
LIB="${WORK}/liborbis-runtime.a"
[[ -s ${LIB} ]] || die "${LIB} was not produced"

# ⚠ Prove the crash handler is on the kernel's SIGBUS: installCrashHandlers must pass 10 to
# sigaction, and must not pass 7.
stage="$(mktemp -d)"; ( cd "${stage}" && "${ORBSDK_LLVM_BIN}/llvm-ar" x "${LIB}" )
boot=""; for f in "${stage}"/orbis_boot*.o "${stage}"/orbis_boot*.obj; do [[ -e ${f} ]] && { boot="${f}"; break; }; done
[[ -n ${boot} ]] || die "no orbis_boot object in ${LIB}"
dis="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -dr --no-show-raw-insn "${boot}")"
rm -rf "${stage}"
# The argument register is loaded four lines above the relocation: movl, movq, xorl, callq, reloc.
args="$(grep -B4 -E 'R_X86_64_PLT32[[:space:]]+sigaction' <<<"${dis}" | grep -oE 'movl[[:space:]]+\$0x[0-9a-f]+, %edi' | grep -oE '0x[0-9a-f]+' | tr '\n' ' ')"
grep -qw 0xa <<<"${args}" || die "installCrashHandlers does not install a handler on signal 10 (SIGBUS); sigaction got: ${args}"
! grep -qw 0x7 <<<"${args}" || die "installCrashHandlers still installs a handler on 7, Linux's SIGBUS; sigaction got: ${args}"
# Into the sysroot, where cmake/orbsdk.cmake links it (ORB-38).
cp "${LIB}" "$(orbsdk_sysroot "${ABI}")/usr/lib/liborbis-runtime.a"
printf 'ok       %s (sigaction on: %s)\n' "${LIB}" "${args}"

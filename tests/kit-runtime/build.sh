#!/usr/bin/env bash
# Build the kit's runtime library (orbis-porting-kit/runtime) against orbsdk's headers. ORB-34.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# The kit's own build (runtime/build.sh) compiles against the SDK headers, whose signal numbers are
# Linux's, so its crash handler lands on 7 instead of SIGBUS 10. The source names the signals, so a
# rebuild against sysroot/headers/signal.h is the whole fix. Output goes to
# ~/.cache/orbsdk-kit-runtime-<abi>; the kit tree is not touched. tests/opengothic/build.sh links it.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
PORTS="$(cd "${ROOT}/.." && pwd)"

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

KIT="${ORBIS_KIT_DIR:-${PORTS}/orbis-porting-kit}"
COMPAT="${ORBIS_COMPAT_DIR:-${PORTS}/orbis-compat}"
WORK="${HOME}/.cache/orbsdk-kit-runtime-${ABI}"
VERSION="$(awk -F': *' '/^version:/{print $2; exit}' "${ROOT}/llvm.lock")"
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64) HOSTARCH=macos-arm64 ;; Linux/x86_64) HOSTARCH=linux-x64 ;;
  Linux/aarch64|Linux/arm64) HOSTARCH=linux-arm64 ;; *) incomplete "unsupported host" ;;
esac
BIN="${HOME}/.orbis/llvm/${VERSION}/${HOSTARCH}/bin"

[[ -f ${KIT}/runtime/CMakeLists.txt ]] || incomplete "no kit runtime at ${KIT}/runtime"
[[ -s ${ROOT}/build/prefix-${ABI}/lib/liborbsdk-signal.a ]] || incomplete "no ${ABI} runtimes; run scripts/build-runtimes.sh --abi ${ABI}"

# try_compile re-reads the toolchain file without our -D, so it takes these from the environment.
export ORBSDK_ABI="${ABI}" ORBIS_KIT_DIR="${KIT}" ORBIS_COMPAT_DIR="${COMPAT}"
cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${KIT}/runtime" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ROOT}/cmake/orbsdk-runtimes.cmake" \
  -DORBSDK_ABI="${ABI}" -DORBIS_KIT_DIR="${KIT}" -DORBIS_COMPAT_DIR="${COMPAT}" \
  -DCMAKE_BUILD_TYPE=Release >/dev/null || die "configure failed"
ninja -C "${WORK}" >/dev/null || die "build failed"
LIB="${WORK}/liborbis-runtime.a"
[[ -s ${LIB} ]] || die "${LIB} was not produced"

# ⚠ Prove the crash handler is on the kernel's SIGBUS: installCrashHandlers must pass 10 to
# sigaction, and must not pass 7.
stage="$(mktemp -d)"; ( cd "${stage}" && "${BIN}/llvm-ar" x "${LIB}" )
boot=""; for f in "${stage}"/orbis_boot*.o "${stage}"/orbis_boot*.obj; do [[ -e ${f} ]] && { boot="${f}"; break; }; done
[[ -n ${boot} ]] || die "no orbis_boot object in ${LIB}"
dis="$("${BIN}/llvm-objdump" -dr --no-show-raw-insn "${boot}")"
rm -rf "${stage}"
# The argument register is loaded four lines above the relocation: movl, movq, xorl, callq, reloc.
args="$(grep -B4 -E 'R_X86_64_PLT32[[:space:]]+sigaction' <<<"${dis}" | grep -oE 'movl[[:space:]]+\$0x[0-9a-f]+, %edi' | grep -oE '0x[0-9a-f]+' | tr '\n' ' ')"
grep -qw 0xa <<<"${args}" || die "installCrashHandlers does not install a handler on signal 10 (SIGBUS); sigaction got: ${args}"
! grep -qw 0x7 <<<"${args}" || die "installCrashHandlers still installs a handler on 7, Linux's SIGBUS; sigaction got: ${args}"
printf 'ok       %s (sigaction on: %s)\n' "${LIB}" "${args}"

#!/usr/bin/env bash
# The predecessor overlay's own checks, run on runtime/libc-fixes and the assembled sysroot. ORB-39.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
#
# Each check that can pass must also be shown to fail when what it tests is taken away: check-elf.sh
# against images without their parameter sections, the knob rule against its own self-test. The type
# sizes moved to abi/orbis_abi.h when the headers became FreeBSD's (ORB-18, ORB-58): they are the C
# library's own types now, asserted against the kernel with a negative control per patch, so
# test/sizes.c and the "it fails on the SDK's headers" control here had nothing left to prove.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

LF="${ORBSDK_ROOT}/runtime/libc-fixes"
SR="${ORBSDK_SYSROOT}"
CC="${ORBSDK_LLVM_BIN}/clang"; CXX="${ORBSDK_LLVM_BIN}/clang++"
[[ -f ${SR}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
[[ -s ${ORBSDK_SYSROOT}/usr/lib/crt1.o ]] || incomplete "no crt; run scripts/build-sysroot.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

DEFS=(-D__PS4__ -DPS4 -D__ORBIS__)
ON_SYSROOT=(--target=x86_64-unknown-freebsd11 --sysroot="${SR}" "${DEFS[@]}")

# 1. The declarations real consumers reach for: malloc_usable_size through <stdlib.h>, sigevent's
#    SIGEV_THREAD fields, sa_sigaction, -ENODATA and sigaltstack. Each one broke a build once.
"${CC}" "${ON_SYSROOT[@]}" -fsyntax-only "${LF}/test/declarations.c" || die "declarations.c does not compile on the sysroot"
printf 'ok       declarations.c on the sysroot\n'

# 2. Every header in sysroot/headers stands alone, in C or C++ as its contents require.
n=0
for h in $(cd "${ORBSDK_ROOT}/sysroot/headers" && find . -name '*.h' | sed 's|^\./||' | sort); do
  if grep -qE '^\s*(namespace|template)\b' "${ORBSDK_ROOT}/sysroot/headers/${h}"; then
    printf '#include <%s>\nint main(){return 0;}\n' "${h}" > "${WORK}/one.cpp"
    "${CXX}" "${ON_SYSROOT[@]}" -include orbis_prefix.h -std=c++17 -fsyntax-only "${WORK}/one.cpp" || die "${h} is not self-contained"
  else
    printf '#include <%s>\nint main(void){return 0;}\n' "${h}" > "${WORK}/one.c"
    "${CC}" "${ON_SYSROOT[@]}" -fsyntax-only "${WORK}/one.c" || die "${h} is not self-contained"
  fi
  n=$((n+1))
done
printf 'ok       %d headers are self-contained\n' "${n}"

# 3. orbsdk's crt (ORB-36): a program and a module linked on the sysroot keep the crt contract, and
#    the check refuses the same images without their parameter sections.
[[ -x ${ORBSDK_BIN}/orbis-clang ]] || incomplete "no orbis-clang; run scripts/build-sysroot.sh"
CRTCHK="${ORBSDK_ROOT}/runtime/crt/check-elf.sh"
printf 'int main(void) { return 0; }\n' > "${WORK}/crtexe.c"
printf 'int f(void) { return 42; }\n' > "${WORK}/crtmod.c"
"${ORBSDK_BIN}/orbis-clang" "${WORK}/crtexe.c" -o "${WORK}/crtexe.elf" || die "a program does not link on the sysroot"
"${ORBSDK_BIN}/orbis-clang" -shared "${WORK}/crtmod.c" -o "${WORK}/crtmod.elf" 2>&1 | grep -v 'entry symbol _start' || true
"${CRTCHK}" exe "${WORK}/crtexe.elf" >/dev/null || die "the crt breaks its contract in a program"
"${CRTCHK}" module "${WORK}/crtmod.elf" >/dev/null || die "the crt breaks its contract in a module"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_process_param "${WORK}/crtexe.elf" "${WORK}/crtexe-decoy.elf"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_module_param "${WORK}/crtmod.elf" "${WORK}/crtmod-decoy.elf"
! "${CRTCHK}" exe "${WORK}/crtexe-decoy.elf" >/dev/null 2>&1 || die "check-elf.sh passes a program without its process parameters"
! "${CRTCHK}" module "${WORK}/crtmod-decoy.elf" >/dev/null 2>&1 || die "check-elf.sh passes a module without its parameters"
printf 'ok       crt: a program and a module keep the crt contract, and images without it are refused\n'

# 4. Every ORBIS_* knob is read through orbis_env_get, and the rule's own self-test fails as it should.
"${LF}/test/check-env-knobs.sh" --self-test >/dev/null 2>&1 || die "check-env-knobs.sh --self-test failed"
"${LF}/test/check-env-knobs.sh" "${LF}/src" >/dev/null || die "a knob in runtime/libc-fixes/src is read with getenv"
"${LF}/test/check-env-knobs.sh" "${ORBSDK_ROOT}/runtime/liborbis/src" >/dev/null || die "a knob in runtime/liborbis/src is read with getenv"
printf 'ok       every ORBIS_* knob goes through orbis_env_get\n'

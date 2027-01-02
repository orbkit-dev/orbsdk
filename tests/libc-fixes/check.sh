#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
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
[[ -f ${SR}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ -s ${ORBSDK_SYSROOT}/usr/lib/crt1.o ]] || incomplete "no crt; run scripts/build-sdk.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

read -ra DEFS <<<"${ORBSDK_DEFS}"
ON_SYSROOT=(--target=x86_64-unknown-freebsd11 --sysroot="${SR}" "${DEFS[@]}")

# 1. The declarations real consumers reach for: malloc_usable_size through <stdlib.h>, sigevent's
#    SIGEV_THREAD fields, sa_sigaction, -ENODATA and sigaltstack. Each one broke a build once.
"${CC}" "${ON_SYSROOT[@]}" -fsyntax-only "${LF}/test/declarations.c" || die "declarations.c does not compile on the sysroot"
printf 'ok       declarations.c on the sysroot\n'

# 2. Every header in sysroot/headers stands alone, in C or C++ as its contents require.
n=0
for h in $(cd "${ORBSDK_ROOT}/sysroot/headers" && find . -name '*.h' | sed 's|^\./||' | sort); do
  [[ -f ${SR}/usr/include/${h} ]] || continue   # one for the other console
  if grep -qE '^\s*(namespace|template)\b' "${ORBSDK_ROOT}/sysroot/headers/${h}"; then
    printf '#include <%s>\nint main(){return 0;}\n' "${h}" > "${WORK}/one.cpp"
    "${CXX}" "${ON_SYSROOT[@]}" -std=c++17 -fsyntax-only "${WORK}/one.cpp" || die "${h} is not self-contained"
  else
    printf '#include <%s>\nint main(void){return 0;}\n' "${h}" > "${WORK}/one.c"
    "${CC}" "${ON_SYSROOT[@]}" -fsyntax-only "${WORK}/one.c" || die "${h} is not self-contained"
  fi
  n=$((n+1))
done
printf 'ok       %d headers are self-contained\n' "${n}"

# 3. orbsdk's crt (ORB-36): a program and a module linked on the sysroot keep the crt contract, and
#    the check refuses the same images without their parameter sections.
[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang ]] || incomplete "no ${ORBSDK_TARGET}-clang; run scripts/build-sdk.sh"
CRTCHK="${ORBSDK_ROOT}/runtime/crt/check-elf.sh"
printf 'int main(void) { return 0; }\n' > "${WORK}/crtexe.c"
printf 'int f(void) { return 42; }\n' > "${WORK}/crtmod.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${WORK}/crtexe.c" -o "${WORK}/crtexe.elf" || die "a program does not link on the sysroot"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" -shared "${WORK}/crtmod.c" -o "${WORK}/crtmod.elf" 2>&1 | grep -v 'entry symbol _start' || true
"${CRTCHK}" exe "${WORK}/crtexe.elf" >/dev/null || die "the crt breaks its contract in a program"
"${CRTCHK}" module "${WORK}/crtmod.elf" >/dev/null || die "the crt breaks its contract in a module"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_process_param "${WORK}/crtexe.elf" "${WORK}/crtexe-decoy.elf"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_module_param "${WORK}/crtmod.elf" "${WORK}/crtmod-decoy.elf"
! "${CRTCHK}" exe "${WORK}/crtexe-decoy.elf" >/dev/null 2>&1 || die "check-elf.sh passes a program without its process parameters"
! "${CRTCHK}" module "${WORK}/crtmod-decoy.elf" >/dev/null 2>&1 || die "check-elf.sh passes a module without its parameters"
printf 'ok       crt: a program and a module keep the crt contract, and images without it are refused\n'

# 4. Settings are read with orbis_env_get: a module has its own environment, so getenv does not see the program's.
! grep -nE '(^|[^_[:alnum:]])getenv[[:space:]]*\(' "${LF}"/src/* "${ORBSDK_ROOT}"/runtime/liborbis/src/* | grep -v 'orbis_env\.cpp:' \
  || die "a setting is read with getenv"
printf 'ok       settings go through orbis_env_get\n'

# 5. The direct-memory pool's block list, on the host: alignment, partial unmaps, reused memory that is zero, and no two live
#    ranges that overlap.
"${HOST_CXX:-c++}" -std=c++17 -O1 -I "${LF}/test/shim" -I "${ORBSDK_ROOT}/runtime/include" \
  -idirafter "${ORBSDK_ROOT}/sysroot/headers" \
  "${LF}/test/mmap_pool_host.cpp" -o "${WORK}/mmap_pool_host" \
  || die "mmap_pool_host.cpp did not compile for the host"
"${WORK}/mmap_pool_host" > "${WORK}/mmap_pool_host.log" 2>&1 \
  || { grep -E "^FAIL" "${WORK}/mmap_pool_host.log" | head -5 >&2; die "the direct-memory pool broke an invariant; the whole log is ${WORK}/mmap_pool_host.log"; }
printf 'ok       the direct-memory pool holds its invariants on the host\n'
LO="${ORBSDK_ROOT}/runtime/liborbis"
"${HOST_CC:-cc}" -O1 -I "${LO}/include" -I "${ORBSDK_ROOT}/runtime/include" -idirafter "${ORBSDK_ROOT}/sysroot/headers" "${LO}/test/jit_host.c" -o "${WORK}/jit_host" \
  && "${WORK}/jit_host" >/dev/null || die "the executable-memory allocator broke an invariant"
printf 'ok       the executable-memory allocator holds its invariants on the host\n'

# Without optimization: a compiler that inlines the calls leaves no frames to count.
"${HOST_CC:-cc}" -O0 -w -I "${ORBSDK_ROOT}/runtime/include" "${LF}/test/backtrace_host.c" "${LF}/src/orbis_backtrace.c" -o "${WORK}/backtrace_host" \
  && "${WORK}/backtrace_host" > "${WORK}/backtrace_host.log" || die "backtrace() lost a frame or wrote past its buffer"
printf 'ok       backtrace() collects its frames on the host\n'

# 6. ⚠ NO CYCLE BETWEEN open AND _open, which cost a console run: the syscall table makes `_open` a
#    jump to `open` so that the whole libc goes through whatever defines `open` (23 of its members
#    call the underscore spelling, fopen among them), and the correction that defines `open` must
#    therefore not call `_open`. A stale archive beside a fresh table is enough to reintroduce it, and
#    the symptom is a stack overflow on the program's first fopen. ORB-59.
printf 'int main(void){return 0;}\n' > "${WORK}/cycle.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${WORK}/cycle.c" -o "${WORK}/cycle.elf" || die "a program does not link"
# Into a file, not through a pipe: grep -q closes the pipe early, and with pipefail that reads as a
# failure of the disassembler rather than a match.
"${ORBSDK_LLVM_BIN}/llvm-objdump" -d --disassemble-symbols=open "${WORK}/cycle.elf" > "${WORK}/open.s" 2>/dev/null \
  || die "open is not in the linked program at all"
! grep -qE '<_open>' "${WORK}/open.s" \
  || die "open calls _open, which is a jump back to open: every fopen would recurse until the stack ends"
grep -q 'sceKernelOpen' "${WORK}/open.s" || die "open does not reach libkernel through sceKernelOpen"
printf 'ok       open reaches the kernel without going through _open\n'

# 7. ⚠ std::filesystem's FOUR *at CALLS, AND THE TWO DIFFERENT ANSWERS THEY GET. ORB-82.
#    libc++'s operations.cpp references openat, unlinkat, fchmodat and utimensat. On this console
#    openat answers EPERM for every path, relative or absolute, through a real dirfd (ORB-67,
#    measured), and the other three are `enosys` entries in runtime/libc/sys/syscalls.tab. So all
#    four are unavailable and each std::filesystem entry point above them fails.
#
#    Two are removed at the source: -DREMOVE_ALL_USE_DIRECTORY_ITERATOR selects the __remove_all that
#    walks with directory_iterator instead of threading descriptors through openat/unlinkat. Two
#    cannot be, because libc++ picks them from AT_FDCWD/AT_SYMLINK_NOFOLLOW and UTIME_OMIT, which
#    this sysroot defines, so orbis_paths.cpp implements them restricted to AT_FDCWD.
#
#    The library that ships is what is read; scripts/build-runtimes.sh passes the define.
at="$("${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${SR}/usr/lib/libc++.a" 2>/dev/null \
  | grep -oE '\b(openat|unlinkat|fchmodat|utimensat)$' | sort -u | tr '\n' ' ')"
[[ ${at} == "fchmodat utimensat " ]] \
  || die "libc++.a wants '${at}', expected fchmodat and utimensat only: was it built without REMOVE_ALL_USE_DIRECTORY_ITERATOR (ORB-82)?"
printf 'ok       std::filesystem in libc++.a does not use openat or unlinkat\n'

# 7b. And the two that remain are defined by us rather than left as ENOSYS stubs. Checked in the
#     archive, because that is what the link sees: a declaration in a header would satisfy a compile
#     and still give the program libc's enosys entry.
for s in fchmodat utimensat; do
  "${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only -g "${SR}/usr/lib/liborbsdk-overrides.a" 2>/dev/null \
    | awk '$2 ~ /^[TDBR]$/ {print $3}' | grep -x "${s}" >/dev/null \
    || die "liborbsdk-overrides.a does not define ${s}; std::filesystem's permissions()/last_write_time() get libc's ENOSYS stub (ORB-82)"
done
printf 'ok       liborbsdk-overrides.a defines fchmodat and utimensat\n'

# 7c. ⚠ AND THE LINKED PROGRAM GETS OURS, NOT THE ENOSYS STUB. Defining a name in an archive does not
#     decide which definition a program receives, which is the whole lesson of section 6. Here it
#     works out because the generated stubs are WEAK — `llvm-nm` shows `W fchmodat` in
#     libc.a:sysstub_fchmodat.S.o — so a strong definition wins with no -u forcing and no ordering
#     rule to remember. That is a property of the generator, not a promise, so it is checked rather
#     than assumed: read the call the linked body makes.
printf '#include <sys/stat.h>\n#include <fcntl.h>\n#include <time.h>\nint main(void){struct timespec t[2]={};\nreturn fchmodat(AT_FDCWD,"/data/x",0400,0)+utimensat(AT_FDCWD,"/data/x",t,0);}\n' \
  > "${WORK}/at.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${WORK}/at.c" -o "${WORK}/at.elf" || die "a program calling fchmodat/utimensat does not link"
"${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${WORK}/at.elf" > "${WORK}/at.nm"
for n in fchmodat utimensat chmod utimes; do
  grep -qE " T ${n}$" "${WORK}/at.nm" || die "a program does not get our ${n} (doc-6)"
done
printf 'ok       a linked program gets our fchmodat, utimensat, chmod and utimes\n'

# 8. ⚠ A PARTIAL OVERLAP WITH ONE OF libc.a's MEMBERS IS A DUPLICATE SYMBOL AT LINK. ORB-76.
#    liborbis.a defines arc4random over Sony's generator. libc.a's gen/arc4random.c.o defines that name
#    and FOUR others in one member, so while liborbis.a defined only three of the five, a program that
#    called arc4random_stir pulled that member for the name we lacked — and it arrived carrying second
#    definitions of the three we had. Measured 2026-09-23: "ld.lld: error: duplicate symbol: arc4random".
#
#    Defining all five in liborbis.a makes the member unreachable. scripts/build-runtimes.sh checks the
#    whole class over both liborbis.a and liborbsdk-overrides.a, which it did not do before this task.
printf '#include <stdlib.h>\nint main(void){arc4random_stir();arc4random_addrandom((void*)"x",1);return (int)arc4random();}\n' \
  > "${WORK}/arc4.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${WORK}/arc4.c" -o "${WORK}/arc4.elf" \
  || die "a program calling arc4random_stir does not link: liborbis.a and libc.a overlap partially (ORB-76)"
# Ours, not the C library's: FreeBSD's arc4random_buf would reach its own arc4_stir, never sceRandom*.
"${ORBSDK_LLVM_BIN}/llvm-objdump" -d --disassemble-symbols=arc4random_buf "${WORK}/arc4.elf" > "${WORK}/a4.s" 2>/dev/null \
  || die "arc4random_buf is not in the linked program"
grep -q 'sceRandomGetRandomNumber' "${WORK}/a4.s" \
  || die "arc4random_buf does not reach sceRandomGetRandomNumber; the program got libc.a's generator"
printf 'ok       the whole arc4random family comes from liborbis.a, over Sony'"'"'s generator\n'

# 8b. THE NEGATIVE CONTROL, and it is the half that matters: an archive with the OLD three-of-five shape
#     must still fail, or the line above passes for reasons that have nothing to do with the fix. Built
#     here rather than described, so it cannot drift away from what liborbis.a used to be.
printf 'void arc4random_buf(void*,unsigned long);\nunsigned arc4random(void){return 0;}\nunsigned arc4random_uniform(unsigned u){return u;}\nvoid arc4random_buf(void*p,unsigned long n){(void)p;(void)n;}\n' \
  > "${WORK}/three.c"
"${CC}" "${ON_SYSROOT[@]}" -O1 -c "${WORK}/three.c" -o "${WORK}/three.o" || die "the control object does not compile"
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${WORK}/libthree.a" "${WORK}/three.o"
# Linked by hand: the driver puts our libraries before the program's, so this archive would not be first.
"${CC}" "${ON_SYSROOT[@]}" -O1 -c "${WORK}/arc4.c" -o "${WORK}/arc4.o" || die "the control program does not compile"
if "${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 -e main --unresolved-symbols=ignore-all "${WORK}/arc4.o" "${WORK}/libthree.a" \
     "${ORBSDK_SYSROOT}/usr/lib/libc.a" -o "${WORK}/three.elf" 2>"${WORK}/three.err"; then
  die "an archive defining three of the five arc4random names linked cleanly; section 8 proves nothing"
fi
grep -q 'duplicate symbol' "${WORK}/three.err" \
  || die "the three-of-five control failed for some other reason: $(head -2 "${WORK}/three.err")"
printf 'ok       and an archive defining three of the five still fails, with a duplicate symbol\n'

# 9. A program that names -lc itself, as many build systems do, still gets our functions and not the C library's.
printf '#include <fcntl.h>\n#include <dlfcn.h>\n#include <stdlib.h>\n#include <sys/socket.h>\nint main(void){if(!dlopen("x.prx",RTLD_LAZY))abort();return open("x",O_RDONLY)+socket(AF_INET,SOCK_STREAM|SOCK_CLOEXEC,0);}\n' \
  > "${WORK}/lc.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${WORK}/lc.c" -lc -lm -o "${WORK}/lc.elf" || die "a program that names -lc does not link"
"${ORBSDK_LLVM_BIN}/llvm-nm" "${WORK}/lc.elf" > "${WORK}/lc.nm"
ours=(sceKernelOpen sceKernelLoadStartModule)
[[ ${ORBSDK_TARGET} != orbis ]] || ours+=(__wrap_socket)
for n in "${ours[@]}"; do
  grep -qE " [TU] ${n}$" "${WORK}/lc.nm" || die "a program that names -lc does not get our functions: no ${n}"
done
printf 'ok       a program that names -lc gets our open, dlopen and socket\n'

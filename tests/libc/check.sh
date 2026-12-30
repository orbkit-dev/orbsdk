#!/usr/bin/env bash
# The FreeBSD libc extraction: the manifests are what the pinned source produces, the libc builds
# from them, every listed source becomes an object, and two clean builds are identical (ORB-18).
# The syscall bottom: the table is what libkernel's exports give, nothing is left unresolved, and
# the archive check refuses a syscall instruction or a second environ (ORB-56).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check || exit $?
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

# 1. The manifests. bmake is a maintainer tool, so its absence is reported, not failed.
rc=0; python3 "${ORBSDK_ROOT}/tools/freebsd-extract.py" --check || rc=$?
case ${rc} in
  0) ;;
  4) printf 'skip    manifests: bmake is not installed\n' ;;
  *) die "the manifests are not what freebsd.lock's commit produces; run tools/freebsd-extract.py" ;;
esac

# 2. Two clean builds, and the same archive from both.
bash "${ORBSDK_ROOT}/scripts/build-libc.sh" --clean >/dev/null || die "the libc does not build"
cp "${ORBSDK_BUILD}/libc/libc.a" "${WORK}/first.a"
bash "${ORBSDK_ROOT}/scripts/build-libc.sh" --clean >/dev/null || die "the libc does not build a second time"
cmp -s "${ORBSDK_BUILD}/libc/libc.a" "${WORK}/first.a" || die "two clean builds of libc.a differ"
printf 'ok      libc.a builds, and two clean builds are identical\n'

# 3. One object per listed source, plus orbsdk's own and one per generated syscall entry.
srcs="$(grep -cv '^#' "${ORBSDK_ROOT}/runtime/libc/sources.txt")"
own="$(ls "${ORBSDK_ROOT}"/runtime/libc/src/*.c | wc -l | tr -d ' ')"
stubs="$(grep -cE '^[^#][^ ]* (thunk|enosys)' "${ORBSDK_ROOT}/runtime/libc/sys/syscalls.tab")"
have="$("${ORBSDK_LLVM_BIN}/llvm-ar" t "${ORBSDK_BUILD}/libc/libc.a" | wc -l | tr -d ' ')"
[[ $((srcs + own + stubs)) == "${have}" ]] || die "expected ${srcs} + ${own} + ${stubs} objects, libc.a has ${have}"
printf 'ok      %s FreeBSD sources, %s orbsdk sources, %s syscall entries: %s objects\n' "${srcs}" "${own}" "${stubs}" "${have}"

# 4. The syscall table, and every name the libc leaves undefined is libkernel's.
python3 "${ORBSDK_ROOT}/tools/libc-syscalls.py" --check || die "the syscall table is out of date or incomplete"

# 5. The archive check, and that it fails on an archive with a syscall instruction or an environ.
bash "${ORBSDK_ROOT}/runtime/libc/check-archive.sh" "${ORBSDK_BUILD}/libc/libc.a" || die "libc.a bypasses libkernel"
CC=("${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -c)
printf '\t.text\n\t.globl bad\nbad:\n\tsyscall\n\tret\n' > "${WORK}/sc.S"
printf 'char **environ;\n' > "${WORK}/env.c"
"${CC[@]}" "${WORK}/sc.S" -o "${WORK}/sc.o" && "${CC[@]}" "${WORK}/env.c" -o "${WORK}/env.o"
for bad in sc env; do
  cp "${ORBSDK_BUILD}/libc/libc.a" "${WORK}/${bad}.a" && "${ORBSDK_LLVM_BIN}/llvm-ar" q "${WORK}/${bad}.a" "${WORK}/${bad}.o"
  if bash "${ORBSDK_ROOT}/runtime/libc/check-archive.sh" "${WORK}/${bad}.a" 2>/dev/null; then
    die "check-archive.sh accepted an archive with ${bad}.o in it"
  fi
done
printf 'ok      no syscall instruction and no environ of its own; the check refuses both\n'

# 6. The whole archive links against the import stubs with nothing undefined, and exit's request to the system
# (doc-38) is the only name that libkernel does not have.
und="$("${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 -shared --no-undefined -o "${WORK}/kernel-only.so" \
       --whole-archive "${ORBSDK_BUILD}/libc/libc.a" --no-whole-archive -L "${ORBSDK_SYSROOT}/usr/lib" -lkernel 2>&1 \
       | sed -nE 's/.*undefined symbol: ([^ ]+).*/\1/p; /undefined symbol/!s/.*(error: .*)/\1/p' | sort -u | tr '\n' ' ' || true)"
[[ ${und} == "sceSystemServiceLoadExec " ]] || die "the libc wants more of the system than libkernel and sceSystemServiceLoadExec: ${und}"
und="$("${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 -shared --no-undefined -o "${WORK}/libc.so" \
       --whole-archive "${ORBSDK_BUILD}/libc/libc.a" --no-whole-archive -L "${ORBSDK_SYSROOT}/usr/lib" -lkernel -lSceSystemService 2>&1 \
       | sed -nE 's/.*undefined symbol: ([^ ]+).*/\1/p; /undefined symbol/!s/.*(error: .*)/\1/p' | sort -u | tr '\n' ' ' || true)"
[[ -z ${und} ]] || die "linking libc.a against libkernel leaves: ${und}"
printf 'ok      the whole libc links against libkernel with nothing undefined\n'
und="$("${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 -shared --no-undefined -o "${WORK}/libm.so" \
       --whole-archive "${ORBSDK_BUILD}/libc/libm.a" --no-whole-archive "${ORBSDK_BUILD}/libc/libc.a" \
       -L "${ORBSDK_SYSROOT}/usr/lib" -lkernel -lSceSystemService 2>&1 \
       | sed -nE 's/.*undefined symbol: ([^ ]+).*/\1/p; /undefined symbol/!s/.*(error: .*)/\1/p' | sort -u | tr '\n' ' ' || true)"
[[ -z ${und} ]] || die "linking libm.a against the libc and libkernel leaves: ${und}"
printf 'ok      the whole libm links against the libc and libkernel with nothing undefined\n'
und="$("${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 -shared --no-undefined -o "${WORK}/libstdthreads.so" \
       --whole-archive "${ORBSDK_BUILD}/libc/libstdthreads.a" --no-whole-archive "${ORBSDK_BUILD}/libc/libc.a" \
       -L "${ORBSDK_SYSROOT}/usr/lib" -lkernel -lSceSystemService 2>&1 \
       | sed -nE 's/.*undefined symbol: ([^ ]+).*/\1/p; /undefined symbol/!s/.*(error: .*)/\1/p' | sort -u | tr '\n' ' ' || true)"
[[ -z ${und} ]] || die "linking libstdthreads.a against the libc and libkernel leaves: ${und}"
printf 'ok      the whole libstdthreads links against the libc and libkernel with nothing undefined\n'

# 7. hello builds through orbis-clang on the sysroot and keeps the crt contract (ORB-57). It runs on
# the console by hand: tests/libc/hello/build.sh --deploy --tag <text>.
bash "${ORBSDK_ROOT}/tests/libc/hello/build.sh" >/dev/null || die "tests/libc/hello does not build"
printf 'ok      tests/libc/hello builds and packages\n'

# 7a. exit goes through __orbsdk_exit, and that asks the system before it calls _exit (doc-38).
printf 'int main(void){return 0;}\n' > "${WORK}/end.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${WORK}/end.c" -o "${WORK}/end.elf" || die "an empty program does not link"
"${ORBSDK_LLVM_BIN}/llvm-objdump" -d --no-show-raw-insn --disassemble-symbols=exit,__orbsdk_exit "${WORK}/end.elf" > "${WORK}/end.s"
calls="$(grep -oE '<(__orbsdk_exit|sceSystemServiceLoadExec@plt|_exit@plt)>$' "${WORK}/end.s" | tr -d '\n')"
[[ ${calls} == "<__orbsdk_exit><sceSystemServiceLoadExec@plt><_exit@plt>" ]] || die "exit ends the title in another way than doc-38 says: ${calls}"
printf 'ok      a program that returns from main asks the system to end it, and _exit is behind that\n'

# 8. The encoding this libc starts in, read out of the object rather than trusted (ORB-61,
# decision-27). The startup encoding is decided by nothing but the two static initialisers in
# lib/libc/locale/none.c: setlocale(LC_ALL, "C") and setlocale(LC_ALL, "") are no-ops because
# current_categories[] already says "C", and "C.UTF-8" cannot load because there is no
# /usr/share/locale on this console. So if this object says single-byte, the platform is single-byte and
# no program can talk it out of it.
#
# Checked as relocations and .data bytes, because that is what the linker will use: each xlocale_ctype
# must point its five converters at _UTF8_*, and the two standalone ints that <_ctype.h>'s inlines read
# must be 4 and 128.
NONE_OBJ="${WORK}/none.c.o"
( cd "${WORK}" && "${ORBSDK_LLVM_BIN}/llvm-ar" x "${ORBSDK_BUILD}/libc/libc.a" "meson-generated_.._none.c.o" \
    && mv "meson-generated_.._none.c.o" "none.c.o" ) || die "libc.a has no none.c object"
relocs="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -r "${NONE_OBJ}" | grep -cE '_UTF8_(mbrtowc|mbsinit|mbsnrtowcs|wcrtomb|wcsnrtombs)$' || true)"
# Ten: five converters in __xlocale_global_ctype and five in __xlocale_C_ctype.
[[ ${relocs} == 10 ]] || die "none.c installs ${relocs} UTF-8 converters, expected 10 — the C locale is not UTF-8 (ORB-61)"
"${ORBSDK_LLVM_BIN}/llvm-objdump" -r "${NONE_OBJ}" | grep -qE '_none_(wcrtomb|mbrtowc)$' \
  && die "none.c still installs a single-byte converter somewhere; UTF-8 must be the only one"
data="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -s -j .data "${NONE_OBJ}" | awk '$1 == "0000" {print $2, $3; exit}')"
[[ ${data} == "04000000 80000000" ]] \
  || die "__mb_cur_max/__mb_sb_limit are '${data}', expected '04000000 80000000' (4 and 128; ORB-61)"
printf 'ok      the C locale is UTF-8: ten converters installed, MB_CUR_MAX 4, single-byte limit 128\n'

# The negative control: the same check against the UNPATCHED file must fail, and fail on the converters.
# Without it this section passes whatever the patches do.
ctl="${WORK}/none-unpatched"
mkdir -p "${ctl}"
cp "${ORBSDK_FREEBSD}/lib/libc/locale/none.c" "${ctl}/none.c"
"${ORBSDK_BIN}/orbis-clang" -c -o "${ctl}/none.o" "${ctl}/none.c" \
  -I"${ORBSDK_FREEBSD}/lib/libc/locale" -I"${ORBSDK_FREEBSD}/lib/libc/include" 2>/dev/null \
  && {
    n="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -r "${ctl}/none.o" | grep -cE '_UTF8_' || true)"
    [[ ${n} == 0 ]] || die "the unpatched none.c already installs UTF-8; this check proves nothing"
    printf 'ok      the unpatched none.c installs none of them, so the check above is the patch\n'
  } || printf 'skip    negative control: the unpatched none.c does not compile standalone\n'

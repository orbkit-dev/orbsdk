#!/usr/bin/env bash
# Build libc++, libc++abi and libunwind from the pinned LLVM source, for the console.
# See decision-2 (why from source) and decision-8 (why this LLVM and not the host's). ORB-1.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# What this replaces: the SDK ships a prebuilt libc++ 11 from December 2021, compiled against musl
# headers. It therefore carries the wrong st_size offset, Linux's ETIMEDOUT 110 where this kernel
# returns 60, and a 40-byte pthread_mutex_t, and its <concepts> is a synopsis-only stub. Four pieces
# of machinery in the predecessor overlay exist only because of those four facts.
#
# Built against the assembled sysroot, which is FreeBSD 11's headers over orbsdk's own libc since
# ORB-18 — so this runs after scripts/build-sysroot.sh and scripts/build-libc.sh, and the sysroot is
# assembled once more afterwards. doc-10 has the order and why it is a cycle.
set -euo pipefail

# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"
WORK="${ORBSDK_BUILD}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

usage() { cat >&2 <<EOF
usage: build-runtimes.sh [--clean] [--jobs N]

Builds into \${ORBIS_BUILD:-<repo>/build}/runtimes and installs into .../prefix, against the
assembled sysroot (scripts/build-sysroot.sh, then scripts/build-libc.sh, then this).

Environment:
    ORBIS_CACHE        where fetch-llvm.sh put the toolchain (default ~/.orbis)
EOF
exit 2; }

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
CLEAN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clean) CLEAN=1 ;;
    --jobs)  shift; JOBS="${1:?--jobs needs a number}" ;;
    -h|--help) usage ;;
    *) printf 'unknown option: %s\n' "$1" >&2; usage ;;
  esac
  shift
done

# --- inputs ------------------------------------------------------------------

[[ -n ${ORBSDK_LLVM_VERSION} ]] || incomplete "cannot read version from llvm.lock"


SRC="${ORBSDK_LLVM}/src/runtimes"
[[ -d ${SRC} ]] || incomplete "no LLVM source at ${SRC}; run scripts/fetch-llvm.sh"
[[ -x ${ORBSDK_LLVM_BIN}/clang ]] || incomplete "no pinned clang at ${ORBSDK_LLVM_BIN}/clang; run scripts/fetch-llvm.sh"

[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
[[ -s ${ORBSDK_SYSROOT}/usr/lib/libc.a ]]  || incomplete "the sysroot has no libc; run scripts/build-libc.sh, then scripts/build-sysroot.sh"

command -v cmake >/dev/null || incomplete "cmake is not on PATH"
command -v ninja >/dev/null || incomplete "ninja is not on PATH"

# --- patches ------------------------------------------------------------------
#
# The LLVM source in the cache is shared and re-extractable, so patching it is safe only if the
# patches live here and are applied by this script. Idempotency is by `patch --reverse --dry-run`
# rather than a stamp file: a stamp can outlive the tree it describes.
apply_patches() {
  local src="${ORBSDK_LLVM}/src" p
  shopt -s nullglob
  for p in "${ORBSDK_ROOT}"/sysroot/patches/*.patch; do
    # Forward first. `patch --reverse --dry-run` is NOT a reliable "already applied" test — on an
    # unpatched tree it can match the hunks in reverse and exit 0, which silently skips the patch
    # and leaves the build failing on the very errors the patch exists to remove.
    if patch -d "${src}" -p1 --forward --dry-run --silent < "${p}" >/dev/null 2>&1; then
      patch -d "${src}" -p1 --forward --silent < "${p}" >/dev/null \
        || die "$(basename "${p}") passed a dry run and then failed to apply"
      printf 'patch  %s applied\n' "$(basename "${p}")"
    elif patch -d "${src}" -p1 --reverse --dry-run --silent < "${p}" >/dev/null 2>&1; then
      printf 'patch  %s already applied\n' "$(basename "${p}")"
    else
      die "cannot apply $(basename "${p}") to ${src}.
The cached source may be a different LLVM than llvm.lock names, or already modified by hand.
Delete ${src} and re-run scripts/fetch-llvm.sh to start from a clean tree."
    fi
  done
  shopt -u nullglob
}
apply_patches

BUILD="${WORK}/runtimes"
PREFIX="${ORBSDK_PREFIX}"
(( CLEAN )) && rm -rf "${BUILD}" "${PREFIX}"

# --- what compiler-rt is here for --------------------------------------------
#
# The compiler's own builtins: __divti3 and the rest of the 128-bit arithmetic, the atomics a
# misaligned or oversized _Atomic needs, and the soft float helpers. A C library does not have them,
# and libc++'s filesystem clock does 128-bit division, so every C++ program needs them. Only the
# builtins are built — no sanitizers, no profiling, no ORC. The SDK ships a prebuilt
# libclang_rt.builtins-x86_64.a; this is ours, from the pinned source, for decision-2's reason.

# --- the target --------------------------------------------------------------
#
# decision-15. The predecessor tree used x86_64-pc-freebsd12-elf, which predefines __FreeBSD__ 12 —
# the ino64 release — beside headers pinned to 11.4 precisely to stay before it.
TRIPLE="x86_64-unknown-freebsd11"

# One header source: the assembled sysroot. Nothing from the SDK's include directory is named here —
# its musl is not on the path at all since ORB-18, and the SDK's own headers reach the compiler as a
# layer of the sysroot (scripts/build-sysroot.sh). What the rest of orbsdk compiles with is in
# orbis-common.cfg, and this list is the same, so that this build sees the same declarations.
#
# The sysroot's own usr/include/c++/v1 is the libc++ of the PREVIOUS build. Every C++ compile below
# passes -nostdinc++ and names the headers it wants, and the runtimes build does the same for its
# own sources, so that copy is never read here.
#
# ⚠ REMOVE_ALL_USE_DIRECTORY_ITERATOR IS NOT A TUNING KNOB, IT IS THE ONLY WAY std::filesystem's
# remove_all CAN WORK ON THIS CONSOLE. ORB-82. libc++ carries two implementations of __remove_all
# (libcxx/src/filesystem/operations.cpp:822-830) and selects between them on this macro alone, which
# it defines for _LIBCPP_WIN32API and __MVS__ only. The implementation it would otherwise pick threads
# file descriptors through the recursion with openat(2) and unlinkat(2), and on this console openat
# returns EPERM for every path it is given, relative or absolute (ORB-67, measured), while unlinkat is
# an enosys entry in runtime/libc/sys/syscalls.tab. So that implementation cannot remove anything.
#
# The general implementation walks with directory_iterator and calls remove, and both of those are
# measured working here: tests/g1-smoke iterates a directory, and runtime/libc-fixes/src/orbis_paths.cpp
# implements remove on sceKernelUnlink/sceKernelRmdir. This define is also what removes openat and
# unlinkat from libc++.a's undefined symbols, which tests/runtimes/check.sh asserts.
#
# ⚠ The cost, in libc++'s own words: the directory_iterator implementation "is vulnerable to some race
# conditions, see https://reviews.llvm.org/D118134". Another process swapping a directory for a symlink
# mid-walk is the case it cannot defend against. Accepted here; whether that matters on a console
# running one title is a judgement, not something this tree measured.
#
# The macro is tested with `#if defined(...)` and libc++'s own `#define` sits inside a guard that is
# false on this target, so passing it here selects the implementation with no redefinition.
read -ra DEFS <<<"${ORBSDK_DEFS}"
FLAGS=(
  "--target=${TRIPLE}"
  "--sysroot=${ORBSDK_SYSROOT}"
  "-fPIC" "-funwind-tables"
  "${DEFS[@]}"
  "-DREMOVE_ALL_USE_DIRECTORY_ITERATOR"
)
CFLAGS="${FLAGS[*]}"

printf 'llvm     %s (%s)\n' "${ORBSDK_LLVM_VERSION}" "${ORBSDK_HOSTARCH}"
printf 'sysroot  %s\n' "${ORBSDK_SYSROOT}"
printf 'triple   %s\n' "${TRIPLE}"
printf 'build    %s\n' "${BUILD}"

# --- configure ---------------------------------------------------------------
#
# CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY stops CMake from trying to link and run a test
# executable for a console that is not here.
#
# ⚠ CMAKE_SYSTEM_NAME is FreeBSD, not Generic, and that is load-bearing rather than cosmetic.
# Generic tells CMake the platform cannot link shared libraries, whereupon it silently converts
# libunwind's unconditional `add_library(unwind_shared SHARED)` (libunwind/src/CMakeLists.txt:150 —
# only its EXCLUDE_FROM_ALL is conditional) into a static library with the same output name as
# unwind_static, and ninja refuses: "multiple rules generate lib/libunwind.a". libcxx warns the same
# way. Naming the platform FreeBSD keeps the shared targets shared, so being excluded from ALL is
# enough to never build them. It is also simply true: the kernel is FreeBSD.
cmake -G Ninja -S "${SRC}" -B "${BUILD}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${PREFIX}" \
  -DCMAKE_SYSTEM_NAME=FreeBSD \
  -DCMAKE_SYSTEM_PROCESSOR=x86_64 \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DCMAKE_C_COMPILER="${ORBSDK_LLVM_BIN}/clang" \
  -DCMAKE_CXX_COMPILER="${ORBSDK_LLVM_BIN}/clang++" \
  -DCMAKE_ASM_COMPILER="${ORBSDK_LLVM_BIN}/clang" \
  -DCMAKE_ASM_COMPILER_TARGET="${TRIPLE}" \
  -DCMAKE_ASM_FLAGS="${CFLAGS}" \
  -DCMAKE_AR="${ORBSDK_LLVM_BIN}/llvm-ar" \
  -DCMAKE_RANLIB="${ORBSDK_LLVM_BIN}/llvm-ranlib" \
  -DCMAKE_NM="${ORBSDK_LLVM_BIN}/llvm-nm" \
  -DCMAKE_C_COMPILER_TARGET="${TRIPLE}" \
  -DCMAKE_CXX_COMPILER_TARGET="${TRIPLE}" \
  -DCMAKE_C_FLAGS="${CFLAGS}" \
  -DCMAKE_CXX_FLAGS="${CFLAGS}" \
  -DLLVM_ENABLE_RUNTIMES="compiler-rt;libcxx;libcxxabi;libunwind" \
  -DCOMPILER_RT_BUILD_BUILTINS=ON \
  -DCOMPILER_RT_BUILD_SANITIZERS=OFF \
  -DCOMPILER_RT_BUILD_XRAY=OFF \
  -DCOMPILER_RT_BUILD_LIBFUZZER=OFF \
  -DCOMPILER_RT_BUILD_PROFILE=OFF \
  -DCOMPILER_RT_BUILD_MEMPROF=OFF \
  -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
  -DCOMPILER_RT_BUILD_ORC=OFF \
  -DCOMPILER_RT_BUILD_GWP_ASAN=OFF \
  -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON \
  -DCOMPILER_RT_BAREMETAL_BUILD=ON \
  -DLIBCXX_HAS_MUSL_LIBC=OFF \
  -DLIBCXX_ENABLE_SHARED=OFF \
  -DLIBCXX_ENABLE_STATIC=ON \
  -DLIBCXX_CXX_ABI=libcxxabi \
  -DLIBCXX_ENABLE_FILESYSTEM=ON \
  -DLIBCXX_USE_COMPILER_RT=ON \
  -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
  -DLIBCXX_INCLUDE_TESTS=OFF \
  -DLIBCXXABI_ENABLE_SHARED=OFF \
  -DLIBCXXABI_ENABLE_STATIC=ON \
  -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
  -DLIBCXXABI_USE_COMPILER_RT=ON \
  -DLIBCXXABI_INCLUDE_TESTS=OFF \
  -DLIBUNWIND_ENABLE_SHARED=OFF \
  -DLIBUNWIND_ENABLE_STATIC=ON \
  -DLIBUNWIND_IS_BAREMETAL=ON \
  -DLIBUNWIND_USE_COMPILER_RT=ON \
  -DLIBUNWIND_INCLUDE_TESTS=OFF \
  || die "configure failed"

# --- build -------------------------------------------------------------------

cmake --build "${BUILD}" --parallel "${JOBS}" || die "build failed"
cmake --install "${BUILD}" >/dev/null || die "install failed"

# --- prove it is what it claims ---------------------------------------------
#
# A build that produced nothing, or produced host objects, must not report success.
# ⚠ EVERY MEMBER OF EVERY ARCHIVE, not the archive as a whole and not its first member.
# libunwind's UnwindRegistersRestore.S and UnwindRegistersSave.S were once compiled as mach-o arm64
# while every .c and .cpp beside them was elf64-x86-64, because CMAKE_ASM_FLAGS had been left unset
# and CMake fell back to the host assembler. The archive was readable, its symbol table looked
# plausible, and nothing failed until a title link reported an undefined
# __libunwind_Registers_x86_64_jumpto. A check on one member would have passed.
# compiler-rt installs per-platform, so its archive is named with its directory.
for lib in libc++.a libc++abi.a libunwind.a freebsd/libclang_rt.builtins-x86_64.a; do
  f="${PREFIX}/lib/${lib}"
  [[ -s ${f} ]] || die "${lib} was not produced"
  "${ORBSDK_LLVM_BIN}/llvm-nm" --just-symbol-name "${f}" >/dev/null 2>&1 || die "${lib} is not a readable archive"

  wrong="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -f "${f}" 2>/dev/null \
            | awk '/file format/ && $NF != "elf64-x86-64" { print }')"
  [[ -z ${wrong} ]] || die "${lib} contains objects built for the wrong target:
${wrong}"
done

# libc++ 11 is what we are replacing; the whole point is that this is not it.
ver="$(sed -n 's/^#[[:space:]]*define[[:space:]]*_LIBCPP_VERSION[[:space:]]*\([0-9][0-9]*\).*/\1/p' \
        "${PREFIX}/include/c++/v1/__config" | head -1)"
[[ -n ${ver} ]] || die "cannot read _LIBCPP_VERSION from the installed __config"
# The SDK's is 11000, in libc++ 11's major*1000 scheme; libc++ 16 and later use major*10000, so the
# pinned 22.1.8 reports 220108. The threshold below is 110000 rather than 11000 because it has to
# exclude both schemes' pre-16 values, and the check exists so that a stale install directory cannot
# pass for a fresh build. ⚠ A libc++ 12-15 build would fail this too; that is deliberate, since the
# sysroot is only ever built with the pinned LLVM.
(( ver > 110000 )) || die "installed libc++ reports _LIBCPP_VERSION ${ver}; that is the SDK's, not ours"

# --- libc-fixes: what the C library still does not do (ORB-39, ORB-58) ----------------------------
#
# runtime/libc-fixes is orbis-compat's src/ and tests at ff3c795 (verdicts in doc-11; its crt was
# replaced by ORB-36). Its musl-era members went with musl (ORB-58): the allocator, __map_file, the
# signal members, the stat interposer, the 16-bit wchar_t functions and __cxa_thread_atexit_impl are
# FreeBSD's libc's own work now. What is left is what no C library does on this console — a report
# before abort() where fd 2 goes nowhere, backtrace(3), the C++ guard variables, a usable
# clock_gettime, the memory census and pool, path anchoring, SIGEV_THREAD, and pthread_create's stack
# floor. Each one is a candidate for deletion in ORB-19, which measures them against this libc.
LF="${ORBSDK_ROOT}/runtime/libc-fixes"
LFO="${BUILD}/libc-fixes"; rm -rf "${LFO}"; mkdir -p "${LFO}/obj"
lf_objs=()
for src in "${LF}"/src/*.c "${LF}"/src/*.cpp; do
  [[ ${ORBSDK_TARGET}/${src##*/} != orbis/orbis_stdout.c ]] || continue   # the PlayStation 4 shows stdout itself
  b="$(basename "${src}")"
  o="${LFO}/obj/${b%.*}.o"
  if [[ ${b} == *.cpp ]]; then
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang++" -nostdinc++ -isystem "${PREFIX}/include/c++/v1" ${CFLAGS} \
      -I "${ORBSDK_ROOT}/runtime/include" -include orbis_prefix.h -std=c++17 -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  else
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -I "${ORBSDK_ROOT}/runtime/include" -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  fi
  lf_objs+=("${o}")
done
rm -f "${PREFIX}/lib/liborbis-compat.a"
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbis-compat.a" "${lf_objs[@]}"
want=9; [[ ${ORBSDK_TARGET} == orbis ]] || want=10
[[ ${#lf_objs[@]} == "${want}" ]] || die "libc-fixes: ${#lf_objs[@]} members, expected ${want}"
# ⚠ A NAME THIS ARCHIVE AND THE C LIBRARY BOTH DEFINE IS SAFE ONLY IF THE LIBRARY'S MEMBER DEFINES
# NOTHING ELSE. The link forces each override with -u (orbis-exe.cfg), so our member is pulled first
# and the libc's is never pulled for that name — but if that member also defined some other function
# the program calls, it would be pulled for THAT name and arrive with a second definition of ours.
# The failure is a duplicate symbol at every link, so it is checked here instead.
#
# ⚠ AND IT RUNS OVER liborbis.a TOO, WHICH IT DID NOT UNTIL ORB-76. The rule was written here for
# liborbis-compat.a and never applied to its sibling, and the gap was live rather than theoretical:
# liborbis.a defined arc4random, arc4random_buf and arc4random_uniform, libc.a's gen/arc4random.c.o
# defines those THREE PLUS arc4random_stir and arc4random_addrandom, and a five-line program calling
# arc4random_stir failed to link with "duplicate symbol: arc4random" (measured 2026-09-23).
#
# ⚠ THE RULE HAS AN EXCEPTION THAT THE FIRST VERSION GOT WRONG: a name the libc's member also defines
# is harmless if OUR archive defines it as well, because then the member can never be pulled for it.
# Defining all five arc4random names is exactly that fix, and without this exception the check would
# reject the fix it is asking for.
libc_syms="${LFO}/libc-syms.txt"
"${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only -g --print-file-name "${ORBSDK_SYSROOT}/usr/lib/libc.a" > "${libc_syms}"
check_no_partial_overlap() {  # <archive>
  local ar="$1" ours s m others leftover
  ours="$("${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only -g "${ar}" | awk '$2 ~ /^[TDBR]$/ {print $3}' | sort -u)"
  for s in ${ours}; do
    m="$(awk -v s="${s}" '$NF == s && $(NF-1) ~ /^[TDBR]$/ { print $1; exit }' "${libc_syms}")"
    [[ -n ${m} ]] || continue
    others="$(awk -v m="${m}" -v s="${s}" '$1 == m && $NF != s && $(NF-1) ~ /^[TDBR]$/ { print $NF }' "${libc_syms}" | sort -u)"
    # Only the ones we do NOT define can pull that member in behind our back.
    leftover="$(comm -23 <(printf '%s\n' ${others}) <(printf '%s\n' ${ours}) | tr '\n' ' ')"
    [[ -z ${leftover// /} ]] || die "$(basename "${ar}") and libc.a both define ${s}, and libc.a's member also defines
${leftover}
which this archive does not, so that member is still pulled in for one of those names and arrives with a
second ${s}: duplicate symbol at every link. Define those names here too, or rename the override (ORB-76)."
  done
}
check_no_partial_overlap "${PREFIX}/lib/liborbis-compat.a"

# --- liborbis: the platform library, linked by name (ORB-40) -------------------------------------
#
# The kit's runtime and the overlay's orbis_env and orbis_log, plus orbsdk's own orbis_arc4random and
# orbis_bigheap. orbis_sysconf is gone: it answered _SC_NPROCESSORS_* from a sysctl and NOTHING EVER
# CALLED IT — the C library answers the query itself, and correctly (8 on this console, measured
# 2026-09-23). ORB-78. The libc-fixes members above call into it by name, so -lorbis
# resolves them by ordinary archive extraction.
LO="${ORBSDK_ROOT}/runtime/liborbis"
LOO="${BUILD}/liborbis"; rm -rf "${LOO}"; mkdir -p "${LOO}"
lo_objs=()
for src in "${LO}"/src/*.c "${LO}"/src/*.cpp; do
  # The dialog's structures are not known on the PlayStation 5 (doc-33).
  [[ ${ORBSDK_TARGET}/${src##*/} != prospero/orbis_ime.cpp ]] || continue
  b="$(basename "${src}")"; o="${LOO}/${b%.*}.o"
  if [[ ${b} == *.cpp ]]; then
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang++" -nostdinc++ -isystem "${PREFIX}/include/c++/v1" ${CFLAGS} -I "${LO}/include" \
      -I "${ORBSDK_ROOT}/runtime/include" -include orbis_prefix.h -std=c++17 -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  else
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -I "${LO}/include" -I "${ORBSDK_ROOT}/runtime/include" -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  fi
  lo_objs+=("${o}")
done
rm -f "${PREFIX}/lib/liborbis.a"
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbis.a" "${lo_objs[@]}"
# Eight since ORB-78 removed orbis_sysconf; the count is here so that a source file lost to a rebase or
# a stray rm is a failure rather than a quietly smaller archive.
want=8; [[ ${ORBSDK_TARGET} == orbis ]] || want=7
[[ ${#lo_objs[@]} == "${want}" ]] || die "liborbis: ${#lo_objs[@]} members, expected ${want}"
# No libatomic here: a generic __atomic_* call from a force-loaded member breaks every link, because
# nothing on the link line provides libatomic. (It said "whole-archive" while the overlay was taken
# whole; the forcing is -Wl,-u per name since ORB-57, and the hazard is unchanged.)
! "${ORBSDK_LLVM_BIN}/llvm-nm" -u "${PREFIX}/lib/liborbis-compat.a" | grep -q ' __atomic_' \
  || die "liborbis-compat.a calls a libatomic __atomic_* function; no executable links"
# The same overlap rule as liborbis-compat.a, now that this archive exists. ORB-76: this archive is
# reached by ordinary extraction rather than -u forcing, which makes the hazard worse, not better —
# nothing forces our member first, so the libc's arrives on equal terms.
check_no_partial_overlap "${PREFIX}/lib/liborbis.a"
# Every orbis_* name the force-loaded libc-fixes members leave undefined must be defined here.
lo_def="$("${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only -g "${PREFIX}/lib/liborbis.a" | awk 'NF==3{print $3}' | sort -u)"
for s in $("${ORBSDK_LLVM_BIN}/llvm-nm" -u "${PREFIX}/lib/liborbis-compat.a" | awk '$1=="U"{print $2}' | grep -E '^(orbis_|_ZN5orbis)' | sort -u); do
  "${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only -g "${PREFIX}/lib/liborbis-compat.a" | awk 'NF==3{print $3}' | grep -qxF "${s}" && continue
  grep -qxF "${s}" <<<"${lo_def}" || die "liborbis-compat.a needs ${s}, and neither it nor liborbis.a defines it"
done
# The crash handler must be on the kernel's SIGBUS 10, not Linux's 7 (ORB-34). The argument register
# is loaded a few lines above the sigaction relocation.
dis="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -dr --no-show-raw-insn "${LOO}/orbis_boot.o")"
args="$(grep -B4 -E 'R_X86_64_PLT32[[:space:]]+sigaction' <<<"${dis}" | grep -oE 'movl[[:space:]]+\$0x[0-9a-f]+, %edi' | grep -oE '0x[0-9a-f]+' | tr '\n' ' ')"
grep -qw 0xa <<<"${args}" || die "orbis_boot does not install a handler on signal 10 (SIGBUS); sigaction got: ${args}"
! grep -qw 0x7 <<<"${args}" || die "orbis_boot installs a handler on 7, Linux's SIGBUS; sigaction got: ${args}"

# ⚠ AND PROVE THIS WAS BUILT AGAINST orbsdk's SYSROOT, not some other FreeBSD headers. A path typo
# puts the build on the host's headers or on the SDK's musl, and it still links against everything.
# The three facts are the ones that differ: the kernel's 16-bit mode_t (decision-16), the triple
# (decision-15) and the console's page size (ORB-31).
printf '#include <sys/types.h>\n#include <sys/param.h>\n_Static_assert(sizeof(mode_t) == 2, "mode_t is not the kernel'"'"'s 16 bits");\n_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15s");\n_Static_assert(PAGE_SIZE == 16384, "these are not orbsdk'"'"'s headers");\n' \
  > "${BUILD}/abi-probe.c"
# shellcheck disable=SC2086
"${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -fsyntax-only "${BUILD}/abi-probe.c" \
  || die "the headers this was built with do not have the kernel's struct stat"

printf 'ok       libc++ %s, libc++abi, libunwind, in %s/lib\n' "${ver}" "${PREFIX}"

# ⚠ AND ASSEMBLE THE SYSROOT, because a prefix that is newer than the sysroot is a trap rather than a
# state. Programs link against the sysroot's copy of these archives, so forgetting the last pass of
# the cycle (doc-10) means a product is built against the previous liborbis-compat.a while the libc
# beside it is the new one — which is how a console run was spent on an infinite recursion between an
# old `open` and a new `_open` (ORB-59). One command less to forget.
bash "${ORBSDK_ROOT}/scripts/build-sysroot.sh" || die "the sysroot did not assemble"

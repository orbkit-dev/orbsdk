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
set -euo pipefail

# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"
WORK="${ORBSDK_BUILD}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

usage() { cat >&2 <<EOF
usage: build-runtimes.sh [--clean] [--jobs N]

Builds into \${ORBIS_BUILD:-<repo>/build}/runtimes and installs into .../prefix. The headers have
the kernel's struct stat (16-bit mode_t, decision-16).

Environment:
  OO_PS4_TOOLCHAIN   unpacked OpenOrbis SDK   (default ~/.local/opt/openorbis)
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

[[ -e ${ORBSDK_SDK}/link.x ]] || incomplete "no SDK at ${ORBSDK_SDK} (probed for link.x)"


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

# --- the target --------------------------------------------------------------
#
# decision-15. The predecessor tree used x86_64-pc-freebsd12-elf, which predefines __FreeBSD__ 12 —
# the ino64 release — beside headers pinned to 11.4 precisely to stay before it.
TRIPLE="x86_64-unknown-freebsd11"

# Include order is load-bearing and each position has a failure mode:
#   libc++'s own headers first   — else the SDK's libc++ 11 headers are found instead of the ones
#                                  being built, and the build silently compiles against itself wrong
#   the overlay ahead of the SDK — else musl's __DEFINED_* guards in bits/alltypes.h have already
#                                  fired and the corrections compile to nothing
#   -D_BSD_SOURCE=1              — -std=c++NN sets __STRICT_ANSI__, which hides musl's POSIX
#                                  declarations
#   our headers ahead of both     — the sysroot being built owes nothing to either, and this is
#                                  where a correction the overlay does not carry goes; today that
#                                  is math.h alone (see sysroot/headers/math.h)

FLAGS=(
  "--target=${TRIPLE}"
  "-isysroot" "${ORBSDK_SDK}"
  "-fPIC" "-funwind-tables"
  "-D__PS4__" "-DPS4" "-D__ORBIS__" "-D_BSD_SOURCE=1"
  "-isystem" "${ORBSDK_ROOT}/sysroot/headers"
  "-isystem" "${ORBSDK_SDK}/include"
)
CFLAGS="${FLAGS[*]}"

printf 'llvm     %s (%s)\n' "${ORBSDK_LLVM_VERSION}" "${ORBSDK_HOSTARCH}"
printf 'sdk      %s\n' "${ORBSDK_SDK}"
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
  -DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi;libunwind" \
  -DLIBCXX_HAS_MUSL_LIBC=ON \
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
for lib in libc++.a libc++abi.a libunwind.a; do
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
# The SDK's is 11000. Anything we build is higher, and the check exists so that a stale install
# directory cannot pass for a fresh build.
(( ver > 110000 )) || die "installed libc++ reports _LIBCPP_VERSION ${ver}; that is the SDK's, not ours"

# --- libc-fixes: the predecessor overlay's corrections, built here (ORB-39) -----------------------
#
# runtime/libc-fixes is orbis-compat's src/, crt/ and tests at ff3c795 (verdicts in doc-11), without orbis_cv_fix (ORB-1)
# and orbis_stat's layout translation (decision-16). Same flags as the overlay's build.sh, with the
# pinned LLVM, decision-15's triple and libc++ 22's headers instead of the host clang, freebsd12 and
# the SDK's libc++ 11. orbis_signal.c and orbis_stat_paths.cpp are built into their own archives below.
LF="${ORBSDK_ROOT}/runtime/libc-fixes"
LFO="${BUILD}/libc-fixes"; rm -rf "${LFO}"; mkdir -p "${LFO}/obj" "${LFO}/crt" "${LFO}/libc16"
lf_objs=()
for src in "${LF}"/src/*.c "${LF}"/src/*.cpp; do
  b="$(basename "${src}")"
  case "${b}" in orbis_signal.c|orbis_stat_paths.cpp|orbis_map_file.c) continue ;; esac
  o="${LFO}/obj/${b%.*}.o"
  if [[ ${b} == *.cpp ]]; then
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang++" -nostdinc++ -isystem "${PREFIX}/include/c++/v1" ${CFLAGS} \
      -include orbis_prefix.h -std=c++17 -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  else
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  fi
  lf_objs+=("${o}")
done
# orbis_thread.cpp raises musl's __libc.threads_minus_1 at offset 12 (ORB-50): __lock.lo must still
# test that field (a cmpl $0 against __libc+0x7, PC-relative from the end of a 7-byte instruction).
( cd "${LFO}" && "${ORBSDK_LLVM_BIN}/llvm-ar" x "${ORBSDK_SDK}/lib/libc.a" __lock.lo )
"${ORBSDK_LLVM_BIN}/llvm-objdump" -dr --no-show-raw-insn "${LFO}/__lock.lo" | grep -A1 'cmpl[[:space:]]*$0x0, (%rip)' \
  | grep -q 'R_X86_64_PC32[[:space:]]*__libc+0x7' || die "__lock.lo no longer tests __libc+12; orbis_thread.cpp's offset is wrong"
rm -f "${LFO}/__lock.lo"
# orbis_malloc.c replaces libc.a's malloc.lo (ORB-50): it must define every global that member does.
for s in malloc calloc realloc free __bin_chunk __malloc_donate __malloc_replaced; do
  "${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${LFO}/obj/orbis_malloc.o" | grep -qw "${s}" \
    || die "orbis_malloc.o does not define ${s}; libc.a's malloc.lo would still be extracted"
done
rm -f "${PREFIX}/lib/liborbis-compat.a"
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbis-compat.a" "${lf_objs[@]}"
[[ ${#lf_objs[@]} == 12 ]] || die "libc-fixes: ${#lf_objs[@]} members, expected 12"

# The MIT crt (ORB-5; ORB-36 replaces it). The overlay's flags: no -D, no unwind tables in crt1.
CRTF=(--target="${TRIPLE}" -isysroot "${ORBSDK_SDK}" -isystem "${ORBSDK_ROOT}/sysroot/headers"
      -isystem "${ORBSDK_SDK}/include" -fPIC -O2 -fomit-frame-pointer -fno-stack-protector -Wall -Wextra -std=c11)
"${ORBSDK_LLVM_BIN}/clang" "${CRTF[@]}" -ffunction-sections -fno-asynchronous-unwind-tables -fno-unwind-tables \
  -c "${LF}/crt/orbis_crt1.c" -o "${LFO}/crt/crt1.o" || die "crt1 did not compile"
"${ORBSDK_LLVM_BIN}/clang" "${CRTF[@]}" -funwind-tables -c "${LF}/crt/orbis_crtlib.c" -o "${LFO}/crt/crtlib.o" || die "crtlib did not compile"
"${ORBSDK_LLVM_BIN}/clang" --target="${TRIPLE}" -isysroot "${ORBSDK_SDK}" -c "${LF}/crt/orbis_crti.S" -o "${LFO}/crt/crti.o" || die "crti did not assemble"
"${ORBSDK_LLVM_BIN}/clang" --target="${TRIPLE}" -isysroot "${ORBSDK_SDK}" -c "${LF}/crt/orbis_crtn.S" -o "${LFO}/crt/crtn.o" || die "crtn did not assemble"
mkdir -p "${PREFIX}/lib/crt"; cp "${LFO}"/crt/*.o "${PREFIX}/lib/crt/"

# libc16: six members of the SDK's libc.a that keep a 16-bit mbtowc/mbrtowc, renamed so they call
# the 16-bit copies (the overlay's recipe, with the pinned llvm-ar and llvm-objcopy).
( cd "${LFO}/libc16" && "${ORBSDK_LLVM_BIN}/llvm-ar" x "${ORBSDK_SDK}/lib/libc.a" regcomp.lo regexec.lo fnmatch.lo vfscanf.lo mbtowc.lo mbrtowc.lo )
for m in regcomp regexec fnmatch mbtowc; do
  "${ORBSDK_LLVM_BIN}/llvm-objcopy" --redefine-sym mbtowc=__orbis_libc16_mbtowc "${LFO}/libc16/${m}.lo" "${LFO}/libc16/libc16_${m}.o"
done
for m in vfscanf mbrtowc; do
  "${ORBSDK_LLVM_BIN}/llvm-objcopy" --redefine-sym mbrtowc=__orbis_libc16_mbrtowc "${LFO}/libc16/${m}.lo" "${LFO}/libc16/libc16_${m}.o"
done
rm -f "${LFO}"/libc16/*.lo
[[ $(ls "${LFO}"/libc16/*.o | wc -l | tr -d ' ') == 6 ]] || die "libc16: expected 6 objects"
"${ORBSDK_LLVM_BIN}/llvm-nm" "${LFO}/libc16/libc16_regcomp.o" | grep -q '__orbis_libc16_mbtowc' || die "libc16: the rename did nothing"
rm -rf "${PREFIX}/lib/libc16"; mkdir -p "${PREFIX}/lib/libc16"; cp "${LFO}"/libc16/*.o "${PREFIX}/lib/libc16/"

# --- liborbis: the platform library, linked by name (ORB-40) -------------------------------------
#
# The kit's runtime and the overlay's orbis_env, orbis_log, orbis_sysconf and orbis_timer. The
# libc-fixes members above call into it by name, so -lorbis resolves them without --whole-archive.
LO="${ORBSDK_ROOT}/runtime/liborbis"
LOO="${BUILD}/liborbis"; rm -rf "${LOO}"; mkdir -p "${LOO}"
lo_objs=()
for src in "${LO}"/src/*.c "${LO}"/src/*.cpp; do
  b="$(basename "${src}")"; o="${LOO}/${b%.*}.o"
  if [[ ${b} == *.cpp ]]; then
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang++" -nostdinc++ -isystem "${PREFIX}/include/c++/v1" ${CFLAGS} -I "${LO}/include" \
      -include orbis_prefix.h -std=c++17 -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  else
    # shellcheck disable=SC2086
    "${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -I "${LO}/include" -O2 -Wall -Wextra -c "${src}" -o "${o}" || die "${b} did not compile"
  fi
  lo_objs+=("${o}")
done
rm -f "${PREFIX}/lib/liborbis.a"
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbis.a" "${lo_objs[@]}"
[[ ${#lo_objs[@]} == 10 ]] || die "liborbis: ${#lo_objs[@]} members, expected 10"
# No libatomic here: a generic __atomic_* call from a whole-archive member breaks every link.
! "${ORBSDK_LLVM_BIN}/llvm-nm" -u "${PREFIX}/lib/liborbis-compat.a" | grep -q ' __atomic_' \
  || die "liborbis-compat.a calls a libatomic __atomic_* function; no executable links"
# Every orbis_* name the whole-archive members leave undefined must be defined here.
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

# --- transitional: stat routing ----------------------------------------------------------------
#
# orbsdk links without the predecessor's stat interposer (decision-16), which also provided the only
# working lstat and fstatat in the program and anchored relative paths for stat.
# runtime/libc-fixes/src/orbis_stat_paths.cpp puts those two jobs back without the layout translation. See doc-6.
{
  TR="${BUILD}/transitional"; mkdir -p "${TR}"
  # shellcheck disable=SC2086
  # libc++'s headers FIRST: its <cerrno> and <cstddef> refuse to work behind the C library's.
  "${ORBSDK_LLVM_BIN}/clang++" -nostdinc++ -isystem "${PREFIX}/include/c++/v1" ${CFLAGS} -std=c++17 -O2 \
    -c "${ORBSDK_ROOT}/runtime/libc-fixes/src/orbis_stat_paths.cpp" -o "${TR}/orbis_stat_paths.o" \
    || die "runtime/libc-fixes/src/orbis_stat_paths.cpp did not compile"
  # shellcheck disable=SC2086
  # The SDK's __map_file reads st_size at the wide layout's offset (ORB-45, doc-6).
  "${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -O2 -Wall -Wextra \
    -c "${ORBSDK_ROOT}/runtime/libc-fixes/src/orbis_map_file.c" -o "${TR}/orbis_map_file.o" \
    || die "runtime/libc-fixes/src/orbis_map_file.c did not compile"
  rm -f "${PREFIX}/lib/liborbsdk-transitional.a"
  "${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbsdk-transitional.a" "${TR}/orbis_stat_paths.o" "${TR}/orbis_map_file.o"
  for s in stat lstat fstatat lstat64 fstatat64 __map_file; do
    "${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${PREFIX}/lib/liborbsdk-transitional.a" | grep -qw "${s}" \
      || die "liborbsdk-transitional.a does not define ${s}"
  done
}

# --- transitional: the libc.a members that compiled Linux's signal values in ---------------------
#
# See runtime/libc-fixes/src/orbis_signal.c and ORB-34.
TR="${BUILD}/transitional"; mkdir -p "${TR}"
# shellcheck disable=SC2086
"${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -std=c11 -O2 \
  -c "${ORBSDK_ROOT}/runtime/libc-fixes/src/orbis_signal.c" -o "${TR}/orbis_signal.o" \
  || die "runtime/libc-fixes/src/orbis_signal.c did not compile"
rm -f "${PREFIX}/lib/liborbsdk-signal.a"
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbsdk-signal.a" "${TR}/orbis_signal.o"
# Every global symbol of each replaced libc.a member, or that member can still be extracted.
for s in signal bsd_signal __sysv_signal siginterrupt __block_all_sigs __block_app_sigs __restore_sigs \
         sigaddset sigdelset sigismember sigfillset __libc_current_sigrtmin __libc_current_sigrtmax; do
  "${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${PREFIX}/lib/liborbsdk-signal.a" | grep -qw "${s}" \
    || die "liborbsdk-signal.a does not define ${s}"
done

# ⚠ AND PROVE THE HEADERS ARE THE KERNEL'S. mode_t is corrected by one header on the include path,
# which is exactly the kind of difference that goes wrong silently: a path typo and the build is
# back on the SDK's layout, and links cleanly against everything.
printf '#include <sys/types.h>\n_Static_assert(sizeof(mode_t) == 2, "mode_t is not the kernel'"'"'s 16 bits");\n_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15s");\n' \
  > "${BUILD}/abi-probe.c"
# shellcheck disable=SC2086
"${ORBSDK_LLVM_BIN}/clang" ${CFLAGS} -fsyntax-only "${BUILD}/abi-probe.c" \
  || die "the headers this was built with do not have the kernel's struct stat"

printf 'ok       libc++ %s, libc++abi, libunwind, in %s/lib\n' "${ver}" "${PREFIX}"

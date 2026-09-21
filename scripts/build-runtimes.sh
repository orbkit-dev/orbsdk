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

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE="${ORBIS_CACHE:-${HOME}/.orbis}"
WORK="${ORBIS_BUILD:-${ROOT}/build}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

usage() { cat >&2 <<EOF
usage: build-runtimes.sh [--clean] [--jobs N] [--abi narrow|wide]

Builds into \${ORBIS_BUILD:-<repo>/build}/runtimes-<abi> and installs into .../prefix-<abi>.

  --abi narrow   (default) mode_t is 16 bits, as the kernel has it. sysroot/headers-narrow is in
                 effect. Every object in a program linked against this must be built the same way.
  --abi wide     mode_t stays the SDK's 32 bits. For linking against objects already built wide —
                 today, Mesa — while a single change is being tested. Needs the stat interposers.

Environment:
  OO_PS4_TOOLCHAIN   unpacked OpenOrbis SDK   (default ~/.local/opt/openorbis)
  ORBIS_COMPAT_DIR   the overlay's include/   (default ../orbis-compat)
  ORBIS_CACHE        where fetch-llvm.sh put the toolchain (default ~/.orbis)
EOF
exit 2; }

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
CLEAN=0
ABI=narrow
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clean) CLEAN=1 ;;
    --jobs)  shift; JOBS="${1:?--jobs needs a number}" ;;
    --abi)   shift; ABI="${1:?--abi needs narrow or wide}" ;;
    -h|--help) usage ;;
    *) printf 'unknown option: %s\n' "$1" >&2; usage ;;
  esac
  shift
done

# --- inputs ------------------------------------------------------------------

VERSION="$(awk -F': *' '/^version:/{print $2; exit}' "${ROOT}/llvm.lock")"
[[ -n ${VERSION} ]] || incomplete "cannot read version from llvm.lock"

case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              HOST=macos-arm64 ;;
  Linux/x86_64)              HOST=linux-x64   ;;
  Linux/aarch64|Linux/arm64) HOST=linux-arm64 ;;
  *) incomplete "unsupported host $(uname -s)/$(uname -m)" ;;
esac

LLVM="${CACHE}/llvm/${VERSION}"
SRC="${LLVM}/src/runtimes"
BIN="${LLVM}/${HOST}/bin"
[[ -d ${SRC} ]] || incomplete "no LLVM source at ${SRC}; run scripts/fetch-llvm.sh"
[[ -x ${BIN}/clang ]] || incomplete "no pinned clang at ${BIN}/clang; run scripts/fetch-llvm.sh"

SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"
[[ -e ${SDK}/link.x ]] || incomplete "no SDK at ${SDK} (probed for link.x)"

COMPAT="${ORBIS_COMPAT_DIR:-${ROOT}/../orbis-compat}"
[[ -d ${COMPAT}/include ]] || incomplete "no overlay headers at ${COMPAT}/include"

command -v cmake >/dev/null || incomplete "cmake is not on PATH"
command -v ninja >/dev/null || incomplete "ninja is not on PATH"

# --- patches ------------------------------------------------------------------
#
# The LLVM source in the cache is shared and re-extractable, so patching it is safe only if the
# patches live here and are applied by this script. Idempotency is by `patch --reverse --dry-run`
# rather than a stamp file: a stamp can outlive the tree it describes.
apply_patches() {
  local src="${LLVM}/src" p
  shopt -s nullglob
  for p in "${ROOT}"/sysroot/patches/*.patch; do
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

[[ ${ABI} == narrow || ${ABI} == wide ]] || { printf 'bad --abi: %s\n' "${ABI}" >&2; usage; }

# ⚠ ONE LAYOUT PER PROGRAM. struct stat, and anything else mode_t reaches, must have the same layout
# in every object that is linked together. Two ABIs are therefore two prefixes, never one prefix
# rebuilt in place, so that nothing narrow can be linked by accident into something wide.
BUILD="${WORK}/runtimes-${ABI}"
PREFIX="${WORK}/prefix-${ABI}"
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
ABI_INCLUDE=""
[[ ${ABI} == narrow ]] && ABI_INCLUDE="-isystem ${ROOT}/sysroot/headers-narrow"

FLAGS=(
  "--target=${TRIPLE}"
  "-isysroot" "${SDK}"
  "-fPIC" "-funwind-tables"
  "-D__PS4__" "-DPS4" "-D__ORBIS__" "-D_BSD_SOURCE=1"
  ${ABI_INCLUDE}
  "-isystem" "${ROOT}/sysroot/headers"
  "-isystem" "${COMPAT}/include"
  "-isystem" "${SDK}/include"
)
CFLAGS="${FLAGS[*]}"

printf 'llvm     %s (%s)\n' "${VERSION}" "${HOST}"
printf 'sdk      %s\n' "${SDK}"
printf 'overlay  %s\n' "${COMPAT}"
printf 'triple   %s\n' "${TRIPLE}"
printf 'abi      %s\n' "${ABI}"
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
  -DCMAKE_C_COMPILER="${BIN}/clang" \
  -DCMAKE_CXX_COMPILER="${BIN}/clang++" \
  -DCMAKE_ASM_COMPILER="${BIN}/clang" \
  -DCMAKE_ASM_COMPILER_TARGET="${TRIPLE}" \
  -DCMAKE_ASM_FLAGS="${CFLAGS}" \
  -DCMAKE_AR="${BIN}/llvm-ar" \
  -DCMAKE_RANLIB="${BIN}/llvm-ranlib" \
  -DCMAKE_NM="${BIN}/llvm-nm" \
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
  "${BIN}/llvm-nm" --just-symbol-name "${f}" >/dev/null 2>&1 || die "${lib} is not a readable archive"

  wrong="$("${BIN}/llvm-objdump" -f "${f}" 2>/dev/null \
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

# --- transitional: narrow stat routing -------------------------------------------------------
#
# The narrow ABI removes the predecessor's stat interposer, which also provided the only working
# lstat and fstatat in the program and anchored relative paths for stat. sysroot/transitional/
# puts those two jobs back without the layout translation. See doc-6.
if [[ ${ABI} == narrow ]]; then
  TR="${BUILD}/transitional"; mkdir -p "${TR}"
  # shellcheck disable=SC2086
  # libc++'s headers FIRST: its <cerrno> and <cstddef> refuse to work behind the C library's.
  "${BIN}/clang++" -nostdinc++ -isystem "${PREFIX}/include/c++/v1" ${CFLAGS} -std=c++17 -O2 \
    -c "${ROOT}/sysroot/transitional/orbis_stat_narrow.cpp" -o "${TR}/orbis_stat_narrow.o" \
    || die "sysroot/transitional/orbis_stat_narrow.cpp did not compile"
  rm -f "${PREFIX}/lib/liborbsdk-transitional.a"
  "${BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbsdk-transitional.a" "${TR}/orbis_stat_narrow.o"
  for s in stat lstat fstatat lstat64 fstatat64; do
    "${BIN}/llvm-nm" --defined-only "${PREFIX}/lib/liborbsdk-transitional.a" | grep -qw "${s}" \
      || die "liborbsdk-transitional.a does not define ${s}"
  done
fi

# --- transitional: the libc.a members that compiled Linux's signal values in, both ABIs -----------
#
# See sysroot/transitional/orbis_signal.c and ORB-34.
TR="${BUILD}/transitional"; mkdir -p "${TR}"
# shellcheck disable=SC2086
"${BIN}/clang" ${CFLAGS} -std=c11 -O2 \
  -c "${ROOT}/sysroot/transitional/orbis_signal.c" -o "${TR}/orbis_signal.o" \
  || die "sysroot/transitional/orbis_signal.c did not compile"
rm -f "${PREFIX}/lib/liborbsdk-signal.a"
"${BIN}/llvm-ar" rcs "${PREFIX}/lib/liborbsdk-signal.a" "${TR}/orbis_signal.o"
# Every global symbol of each replaced libc.a member, or that member can still be extracted.
for s in signal bsd_signal __sysv_signal siginterrupt __block_all_sigs __block_app_sigs __restore_sigs \
         sigaddset sigdelset sigismember sigfillset __libc_current_sigrtmin __libc_current_sigrtmax; do
  "${BIN}/llvm-nm" --defined-only "${PREFIX}/lib/liborbsdk-signal.a" | grep -qw "${s}" \
    || die "liborbsdk-signal.a does not define ${s}"
done

# ⚠ AND PROVE THE ABI IS THE ONE ASKED FOR. The two prefixes differ only in one header on the
# include path, which is exactly the kind of difference that goes wrong silently — a path typo and
# a "narrow" build is wide, and links cleanly against everything.
want=2; [[ ${ABI} == wide ]] && want=4
printf '#include <sys/types.h>\n_Static_assert(sizeof(mode_t) == %d, "mode_t is not the %s ABI");\n_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15s");\n' \
  "${want}" "${ABI}" > "${BUILD}/abi-probe.c"
# shellcheck disable=SC2086
"${BIN}/clang" ${CFLAGS} -fsyntax-only "${BUILD}/abi-probe.c" \
  || die "the headers this was built with are not the ${ABI} ABI"

printf 'ok       libc++ %s, libc++abi, libunwind, %s ABI (mode_t %d bytes), in %s/lib\n' \
  "${ver}" "${ABI}" "${want}" "${PREFIX}"

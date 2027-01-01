#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build libc++, libc++abi, libunwind and the compiler's builtins from the pinned LLVM (decision-2, decision-8), then
# orbsdk's own two libraries, and put them into the sysroot. The third step of build-sdk.sh.
#
#   scripts/build-runtimes.sh [--clean] [--jobs N]
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc)"
CLEAN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clean) CLEAN=1 ;;
    --jobs)  shift; JOBS="${1:?--jobs needs a number}" ;;
    -h|--help) orbsdk_usage "$0"; exit 0 ;;
    *) orbsdk_usage "$0" >&2; exit 2 ;;
  esac
  shift
done

LLVM_SRC="${ORBSDK_LLVM}/src"
BUILD="${ORBSDK_BUILD}/runtimes"
PREFIX="${ORBSDK_PREFIX}"
LIB="${ORBSDK_SYSROOT}/usr/lib"
AR="${ORBSDK_LLVM_BIN}/llvm-ar"
NM="${ORBSDK_LLVM_BIN}/llvm-nm"

[[ -x ${ORBSDK_LLVM_BIN}/clang ]] || incomplete "no pinned clang at ${ORBSDK_LLVM_BIN}; run scripts/fetch-llvm.sh"
[[ -s ${LIB}/libc.a ]]            || incomplete "the sysroot has no C library; run scripts/build-sdk.sh"
command -v cmake >/dev/null       || incomplete "cmake is not on PATH"
command -v ninja >/dev/null       || incomplete "ninja is not on PATH"

# The source in the cache is shared by every checkout. The stamp in it says which patches it has; with any other set the
# source is unpacked again.
PATCHES="$(cat "${ORBSDK_ROOT}"/sysroot/patches/*.patch | git hash-object --stdin)"
if [[ $(cat "${LLVM_SRC}/.orbsdk-patches" 2>/dev/null) != "${PATCHES}" ]]; then
  rm -rf "${LLVM_SRC:?}"
  bash "${ORBSDK_ROOT}/scripts/fetch-llvm.sh" --source-only || die "the LLVM source did not unpack"
  for p in "${ORBSDK_ROOT}"/sysroot/patches/*.patch; do
    patch -d "${LLVM_SRC}" -p1 --forward --silent < "${p}" >/dev/null || die "$(basename "${p}") does not apply to LLVM ${ORBSDK_LLVM_VERSION}"
  done
  printf '%s\n' "${PATCHES}" > "${LLVM_SRC}/.orbsdk-patches"
fi

(( ! CLEAN )) || rm -rf "${BUILD:?}" "${PREFIX:?}"

# --- LLVM's runtimes ---
# The flags are written out here and not taken from the driver, whose link is not complete until this script has run.
# REMOVE_ALL_USE_DIRECTORY_ITERATOR: std::filesystem::remove_all without openat and unlinkat, which this kernel refuses.
TRIPLE=x86_64-unknown-freebsd11
# No path of this computer in an object, through __FILE__ or otherwise.
MAP="-ffile-prefix-map=${BUILD}=build -ffile-prefix-map=${LLVM_SRC}=llvm -ffile-prefix-map=${ORBSDK_ROOT}=orbsdk"
FLAGS="--target=${TRIPLE} --sysroot=${ORBSDK_SYSROOT} -fPIC -funwind-tables ${MAP} ${ORBSDK_DEFS}"
CMAKE_FLAGS="${FLAGS} -DREMOVE_ALL_USE_DIRECTORY_ITERATOR"
# CMAKE_SYSTEM_NAME is FreeBSD: for Generic, CMake turns libunwind's shared target into a second libunwind.a.
CONFIG=(
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="${PREFIX}"
  -DCMAKE_SYSTEM_NAME=FreeBSD
  -DCMAKE_SYSTEM_PROCESSOR=x86_64
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
  -DCMAKE_AR="${AR}"
  -DCMAKE_RANLIB="${ORBSDK_LLVM_BIN}/llvm-ranlib"
  -DCMAKE_NM="${NM}"
  -DCMAKE_C_COMPILER="${ORBSDK_LLVM_BIN}/clang"
  -DCMAKE_CXX_COMPILER="${ORBSDK_LLVM_BIN}/clang++"
  -DCMAKE_ASM_COMPILER="${ORBSDK_LLVM_BIN}/clang"
  -DLLVM_ENABLE_RUNTIMES="compiler-rt;libcxx;libcxxabi;libunwind"
  -DCOMPILER_RT_BUILD_BUILTINS=ON
  -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON
  -DCOMPILER_RT_BAREMETAL_BUILD=ON
  -DLIBCXX_CXX_ABI=libcxxabi
  -DLIBCXX_ENABLE_FILESYSTEM=ON
  -DLIBCXX_HAS_MUSL_LIBC=OFF
  -DLIBCXX_INCLUDE_BENCHMARKS=OFF
  -DLIBCXXABI_USE_LLVM_UNWINDER=ON
  -DLIBUNWIND_IS_BAREMETAL=ON
)
for l in C CXX ASM; do CONFIG+=(-DCMAKE_${l}_COMPILER_TARGET="${TRIPLE}" -DCMAKE_${l}_FLAGS="${CMAKE_FLAGS}"); done
for l in LIBCXX LIBCXXABI LIBUNWIND; do
  CONFIG+=(-D${l}_ENABLE_SHARED=OFF -D${l}_ENABLE_STATIC=ON -D${l}_INCLUDE_TESTS=OFF -D${l}_USE_COMPILER_RT=ON)
done
for f in SANITIZERS XRAY LIBFUZZER PROFILE MEMPROF CTX_PROFILE ORC GWP_ASAN; do CONFIG+=(-DCOMPILER_RT_BUILD_${f}=OFF); done
cmake -G Ninja -S "${LLVM_SRC}/runtimes" -B "${BUILD}" "${CONFIG[@]}" || die "configure failed"
cmake --build "${BUILD}" --parallel "${JOBS}" || die "build failed"
cmake --install "${BUILD}" >/dev/null || die "install failed"

for a in libc++.a libc++abi.a libunwind.a libc++experimental.a freebsd/libclang_rt.builtins-x86_64.a; do
  [[ -s ${PREFIX}/lib/${a} ]] || die "${a} was not produced"
  # Every member: CMake once took the computer's own assembler for libunwind's .S files alone.
  wrong="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -f "${PREFIX}/lib/${a}" | awk '/file format/ && $NF != "elf64-x86-64"')"
  [[ -z ${wrong} ]] || die "${a} has objects that are not for the console: ${wrong}"
  cp "${PREFIX}/lib/${a}" "${LIB}/"
done
rm -rf "${ORBSDK_SYSROOT:?}/usr/include/c++"
mkdir "${ORBSDK_SYSROOT}/usr/include/c++"
cp -R "${PREFIX}/include/c++/v1" "${ORBSDK_SYSROOT}/usr/include/c++/v1"

LICENCES="${ORBSDK_SYSROOT}/usr/share/licenses"
mkdir -p "${LICENCES}/LLVM" "${LICENCES}/orbsdk"
for l in compiler-rt libcxx libcxxabi libunwind; do cp "${LLVM_SRC}/${l}/LICENSE.TXT" "${LICENCES}/LLVM/LICENSE-${l}.TXT"; done
python3 "${ORBSDK_ROOT}/scripts/notices.py" "${BUILD}" "llvm=${LLVM_SRC}" > "${LICENCES}/LLVM/NOTICES" || die "no notices of LLVM's runtimes"
cp "${ORBSDK_ROOT}/LICENSE" "${LICENCES}/orbsdk/"

# --- orbsdk's own libraries: runtime/libc-fixes and runtime/liborbis (doc-11, doc-10) ---
OBJECTS="${ORBSDK_BUILD}/objects"
rm -rf "${OBJECTS:?}"; mkdir -p "${OBJECTS}"
read -ra CC <<<"${FLAGS}"
CC+=(-I "${ORBSDK_ROOT}/runtime/include" -O2 -Wall -Wextra -Werror)
archive() { # archive <library> <source>...
  local lib="$1" src o objs=(); shift
  for src in "$@"; do
    o="${OBJECTS}/$(basename "${src}").o"; objs+=("${o}")
    if [[ ${src} == *.cpp ]]; then
      "${ORBSDK_LLVM_BIN}/clang++" "${CC[@]}" -std=c++17 -include orbis_prefix.h -c "${src}" -o "${o}" || die "${src} did not compile"
    else
      "${ORBSDK_LLVM_BIN}/clang" "${CC[@]}" -c "${src}" -o "${o}" || die "${src} did not compile"
    fi
  done
  rm -f "${LIB:?}/${lib}"
  "${AR}" rcs "${LIB}/${lib}" "${objs[@]}"
}
FIXES=()
for f in "${ORBSDK_ROOT}"/runtime/libc-fixes/src/*.c*; do
  # The PlayStation 4 shows a program's stdout itself (doc-33).
  [[ ${ORBSDK_TARGET} == orbis && ${f} == */orbis_stdout.c ]] || FIXES+=("${f}")
done
archive liborbsdk-overrides.a "${FIXES[@]}"
archive liborbis.a "${ORBSDK_ROOT}"/runtime/liborbis/src/*.c*

# A function that both we and libc.a have is ours only while nothing else pulls in libc.a's object that has it: another
# function of that object would bring a second definition of ours, and no program would link.
defined() { "${NM}" --defined-only -g "$@" | awk 'NF>=3 && $(NF-1) ~ /^[TDBR]$/'; }
defined --print-file-name "${LIB}/libc.a" > "${OBJECTS}/libc.txt"
for a in liborbsdk-overrides.a liborbis.a; do
  defined "${LIB}/${a}" | awk '{print $NF}' | sort -u > "${OBJECTS}/ours.txt"
  clash="$(awk 'NR==FNR {ours[$1]; next}
                {object=$1; name=$NF; if (name in ours) both[object]=name; else other[object]=other[object] " " name}
                END {for (o in both) if (o in other) print both[o] ", beside" other[o]}' "${OBJECTS}/ours.txt" "${OBJECTS}/libc.txt")"
  [[ -z ${clash} ]] || die "${a} and one object of libc.a both have ${clash}. Define those here too (decision-20)"
done
printf 'ok       libc++, libc++abi, libunwind, builtins, liborbsdk-overrides, liborbis in %s\n' "${LIB}"

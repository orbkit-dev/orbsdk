#!/usr/bin/env bash
# Build OpenGothic on orbsdk's sysroot with cmake/orbsdk.cmake. ORB-1 criterion 4, ORB-38.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# The known-good build lives in ~/.cache/opengothic-ps4 under title TMPS10021 and is not touched: this
# one builds into a separate directory under a separate title id, so both can be installed side by
# side and compared on the same console with the same game data.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

ABI="${ORBSDK_ABI:-wide}"
JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --abi)    shift; ABI="${1:?}" ;;
    --deploy) DEPLOY=1 ;;
    --tag) shift; TAG="${1:?--tag needs text}" ;;
    --host)   shift; HOST="${1:?}" ;;
    --jobs)   shift; JOBS="${1:?}" ;;
    -h|--help) printf 'usage: build.sh [--abi wide|narrow] [--deploy] [--host <ip>] [--jobs N]\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
[[ ${ABI} == wide || ${ABI} == narrow ]] || { printf 'bad --abi: %s\n' "${ABI}" >&2; exit 2; }
# Each ABI installs beside the other and beside the predecessor's TMPS10021.
if [[ ${ABI} == narrow ]]; then
  TITLE_ID="${TITLE_ID:-TMPS10023}"; TITLE="${TITLE:-OpenGothic orbsdk narrow}"
else
  TITLE_ID="${TITLE_ID:-TMPS10022}"; TITLE="${TITLE:-OpenGothic orbsdk}"
fi

# Narrow links the Mesa that tests/mesa/build.sh builds; wide, the predecessor's.
if [[ ${ABI} == narrow ]]; then MESA_DEFAULT="$(orbsdk_mesa_build narrow)"; else MESA_DEFAULT="${ORBSDK_MESA_SRC}/build-orbis"; fi
MESA_BUILD="${ORBIS_MESA_BUILD:-${MESA_DEFAULT}}"
WORK="${ORBSDK_WORK}/opengothic-ps4-orbsdk-${ABI}"

[[ -f ${ORBSDK_OPENGOTHIC}/CMakeLists.txt ]]                    || incomplete "no OpenGothic at ${ORBSDK_OPENGOTHIC}"
# The port's orbsdk branch: it has the stat-interposer switch and no C++20 shim. Its ps4-support
# branch still builds against the SDK's libc++ 11 and is not what this script builds.
grep -q OG_PS4_STAT_INTERPOSER "${ORBSDK_OPENGOTHIC}/CMakeLists.txt" && [[ ! -d ${ORBSDK_OPENGOTHIC}/ps4/cxx20shim ]] \
  || incomplete "${ORBSDK_OPENGOTHIC} is not on its orbsdk branch (git -C ${ORBSDK_OPENGOTHIC} switch orbsdk)"
[[ -f ${ORBSDK_KIT}/cmake/ps4-openorbis.cmake ]]        || incomplete "no kit at ${ORBSDK_KIT}"
[[ -f ${ORBSDK_COMPAT}/build/liborbis-compat.a ]]       || incomplete "no built overlay at ${ORBSDK_COMPAT}"
[[ -f ${MESA_BUILD}/src/amd/vulkan/libvulkan_radeon.a ]] || incomplete "no Mesa build at ${MESA_BUILD}"

# ⚠ Mesa is built wide. A narrow OpenGothic linked against it would carry two struct stat layouts in
# one program — Mesa's shader cache sizes its reads from st_size. Refuse rather than produce it.
if [[ ${ABI} == narrow && ! -f ${MESA_BUILD}/.orbsdk-narrow ]]; then
  die "Mesa at ${MESA_BUILD} is not marked as built narrow; a narrow port cannot link it (ORB-1 4b)"
fi

printf 'abi      %s\n' "${ABI}"
printf 'title    %s\n' "${TITLE_ID}"
printf 'work     %s\n' "${WORK}"
printf 'mesa     %s\n' "${MESA_BUILD}"

# The kit's runtime rebuilt against orbsdk's headers, so its crash handler is on the kernel's SIGBUS
# (ORB-34). The kit's own build is against the SDK's Linux numbers.
SR="$(orbsdk_sysroot "${ABI}")"
[[ -f ${SR}/.orbsdk-${ABI} ]] || incomplete "no ${ABI} sysroot; run scripts/build-sysroot.sh --abi ${ABI}"
[[ -s ${SR}/usr/lib/liborbis-runtime.a ]] || incomplete "no kit runtime in the sysroot; run tests/kit-runtime/build.sh --abi ${ABI}"

# The same configure line OpenGothic's own ps4/build.sh uses, with two differences: the toolchain
# file is orbsdk's sysroot toolchain (ORB-38), and the C++20 shim is off because libc++ 22 has a real <concepts>.
# ⚠ CMake caches the toolchain and the link flags on first configure, and a changed toolchain file
# does not reach them. A cache from before ORB-38 names the kit-wrapping toolchain; drop it.
if [[ -f ${WORK}/CMakeCache.txt ]] && grep -qE 'orbis-tls.ld|orbsdk-runtimes.cmake' "${WORK}/CMakeCache.txt"; then
  printf 'cache    from the old toolchain; removing CMakeCache.txt\n'
  rm -f "${WORK}/CMakeCache.txt"
fi
cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${ORBSDK_OPENGOTHIC}" -B "${WORK}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" \
  -DORBSDK_ABI="${ABI}" \
  -DORBIS_KIT_DIR="${ORBSDK_KIT}" \
  -DORBIS_COMPAT_DIR="${ORBSDK_COMPAT}" \
  -DORBIS_MESA_BUILD="${MESA_BUILD}" \
  -DORBIS_MESA_SRC="${ORBSDK_MESA_SRC}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DPS4_BUILD_PKG=ON \
  -DZK_BUILD_TESTS=OFF \
  -DOG_SOUND_NULL=OFF \
  -DOG_PS4_STAT_INTERPOSER="$([[ ${ABI} == narrow ]] && echo OFF || echo ON)" \
  -DOG_PS4_TITLE_ID="${TITLE_ID}" \
  "-DOG_PS4_TITLE=${TITLE}" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  || die "configure failed"

! grep -q 'orbis-tls.ld' "${WORK}/build.ninja" || die "the link still names orbis-tls.ld (ORB-4)"
grep -q 'ldscripts/orbis.ld' "${WORK}/build.ninja" || die "the link does not name orbsdk's orbis.ld"
# ORB-38: headers and libraries from the sysroot alone.
! cat "${WORK}/build.ninja" "${WORK}/CMakeFiles/rules.ninja" | grep -qE -- '-isysroot|-isystem [^ ]*(openorbis|orbis-compat)|-I[^ ]*(openorbis|orbis-compat)[^ ]*/include' \
  || die "the build still adds SDK or overlay include paths by hand"
cat "${WORK}/build.ninja" "${WORK}/CMakeFiles/rules.ninja" | grep -q -- "--sysroot=${SR}" || die "the build does not use the sysroot"
cmake --build "${WORK}" --target Gothic2Notr -j "${JOBS}" || die "build failed"

ELF="${WORK}/opengothic/Gothic2Notr.elf"
[[ -s ${ELF} ]] || die "no ${ELF}"

# ⚠ Prove the compiler was the pinned one, from the executable itself. The kit finds clang on PATH,
# and the first builds through this script were quietly compiled by the host's clang 23. Every
# object records its compiler in .comment, so the linked executable carries one "clang version"
# per compiler that touched it — which also covers prebuilt archives linked in. There must be
# exactly one, and it must be the pinned version. (An earlier version of this check grepped
# build.ninja, where the Ninja generator does not put the compiler at all — it lives in
# CMakeFiles/rules.ninja — and so it failed a correct build.)
#
# ⚠ "Exactly one" is the goal and not yet the truth. Measured 2026-09-21, the narrow executable
# carries four identities, and each one other than the pinned version is a prebuilt input this
# repository does not build yet. They are listed here with where they come from, so a FIFTH — a new
# leak — fails the build instead of being lost among them:
#
#   11.0.0   the SDK's libc.a — 154 of its members
#   18.1.4   the SDK's libc.a (1321 members), crt1.o, and the overlay's libc16_*.o extracted from it.
#            The SDK's own libc is a mixture of two compiler generations. Replaced in Phase 2.
#   23.1.1   liborbis-compat.a (17 members) and the kit's liborbis-runtime.a (4 members), which their
#            own build scripts compile with whatever clang is on PATH. Rebuilt with the pinned
#            compiler when they merge into this repository (ORB-22).
WANT_LLVM="$(awk -F': *' '/^version:/{print $2; exit}' "${ORBSDK_ROOT}/llvm.lock")"
ACCOUNTED=("clang version 11.0.0" "clang version 18.1.4" "clang version 23.1.1")
mapfile -t IDS < <(strings -a "${ELF}" | grep -oE 'clang version [0-9]+\.[0-9]+\.[0-9]+' | sort -u)
printf '%s\n' "${IDS[@]}" | grep -qx "clang version ${WANT_LLVM}" \
  || die "the pinned compiler ${WANT_LLVM} built nothing in this executable: ${IDS[*]}"
for id in "${IDS[@]}"; do
  [[ ${id} == "clang version ${WANT_LLVM}" ]] && continue
  printf '%s\n' "${ACCOUNTED[@]}" | grep -qx "${id}" \
    || die "unaccounted compiler in the executable: ${id} (known: pinned ${WANT_LLVM}, ${ACCOUNTED[*]})"
done
printf 'ok       compiled by pinned %s; other identities are accounted prebuilt inputs: %s\n' \
  "${WANT_LLVM}" "$(printf '%s ' "${IDS[@]}" | sed "s/clang version ${WANT_LLVM} //; s/clang version //g")"
[[ -s ${ELF} ]] || die "no ${ELF}"

# ⚠ Prove the runtime that got linked is ours. The SDK's libc++ 11 identifies itself through its
# version-specific symbols; ours is 22. A link that quietly took -lc++ from the SDK would produce a
# working game that tests nothing.
if "${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${ELF}" | grep -q '_ZNSt3__1'; then
  die "std:: symbols are still undefined in the executable; the C++ runtime did not link statically"
fi
printf 'ok       %s (%s)\n' "${ELF}" "$(du -h "${ELF}" | cut -f1)"

PKG="$(ls -t "${WORK}"/opengothic/IV0000-"${TITLE_ID}"_00-*.pkg 2>/dev/null | head -1 || true)"
[[ -n ${PKG} && -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${WORK}/opengothic"
printf 'ok       %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }
# The console file must say which build it is: <what>-<tag>-<HHMM>-<date>.pkg. See doc-4.
TAG_SLUG="$(printf '%s' "${TAG:-build}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
"${ORBSDK_KIT}/scripts/ps4/deploy.sh" --pkg "${PKG}" --name "opengothic-${TITLE_ID}-${TAG_SLUG}" --host "${ORBSDK_CONSOLE}" \
  || die "deploy failed"

#!/usr/bin/env bash
# Build Mesa (RADV, zink, EGL, GLES) on the sysroot and install it into the portlibs prefix. Run by
# tools/orbis-portlib.sh build orbis-mesa (decision-17, doc-13).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# meson builds into $ORBSDK_MESA_BUILD with mesa-ps's own options and orbsdk's cross file,
# <root>/bin/<target>.ini (ORB-13). mesa-ps's build-support/orbis/portlib then installs the archives, Mesa's headers and
# the OrbisMesa and ZLIB packages into $ORBSDK_PORTLIBS; it compiles nothing.
set -euo pipefail

# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) printf 'usage: build.sh\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

PREFIX="${ORBSDK_PREFIX}"
BUILD="${ORBSDK_MESA_BUILD}"
WORK="$(dirname "${BUILD}")"
CROSS="${WORK}/cross"


[[ -f ${ORBSDK_MESA_SRC}/meson.build ]]                 || incomplete "no Mesa tree at ${ORBSDK_MESA_SRC}"
[[ -s ${PREFIX}/lib/libc++.a ]]              || incomplete "no runtimes; run scripts/build-runtimes.sh"
[[ -x ${ORBSDK_LLVM_BIN}/clang ]]                        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
command -v nix >/dev/null                    || incomplete "nix is not on PATH; Mesa's host build tools come from nixpkgs#mesa"
# The setup below runs with nodownload, so a fresh checkout gets zlib here; the wrap file has its hash.
[[ -d ${ORBSDK_MESA_SRC}/subprojects/zlib-1.3.1 ]] \
  || ( cd "${ORBSDK_MESA_SRC}" && nix develop nixpkgs#mesa --command meson subprojects download zlib ) \
  || incomplete "meson could not download the zlib subproject"

mkdir -p "${CROSS}/lib/pkgconfig"

# --- the cross file: orbsdk's own, which names orbis-clang and nothing else (ORB-13) --------------
CROSSFILE="${ORBSDK_BIN}/${ORBSDK_TARGET}.ini"
COMMONCFG="${ORBSDK_BIN}/${ORBSDK_TARGET}-common.cfg"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot && -s ${CROSSFILE} ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
# Mesa sees no portlib: the target's pkg-config reads ORBSDK_PORTLIBS, pointed here at an empty prefix.

printf 'tree     %s (%s)\n' "${ORBSDK_MESA_SRC}" "$(git -C "${ORBSDK_MESA_SRC}" rev-parse --short HEAD)"
printf 'build    %s\n' "${BUILD}"

# --- configure: mesa-ps's own options ------------------------------------------------
BUILD_ID="$(printf 'orbsdk-%s-%s' "$(git -C "${ORBSDK_MESA_SRC}" rev-parse HEAD)" sysroot | shasum -a 256 | cut -c1-40)"
# meson --reconfigure keeps the link arguments of the cross file it was set up with; a changed cross
# file needs --wipe.
SETUP=()
if [[ -f ${BUILD}/build.ninja ]]; then
  if cmp -s "${CROSSFILE}" "${BUILD}/.orbsdk-cross.ini" && cmp -s "${COMMONCFG}" "${BUILD}/.orbsdk-common.cfg"; then
    SETUP=(--reconfigure); else SETUP=(--wipe); fi
fi

( cd "${ORBSDK_MESA_SRC}" && nix develop nixpkgs#mesa --command env ORBSDK_PORTLIBS="${CROSS}" \
  meson setup "${BUILD}" "${SETUP[@]}" --cross-file "${CROSSFILE}" \
    -Ddefault_library=static -Dwrap_mode=nodownload \
    -Dzstd=disabled -Dvalgrind=disabled -Dlmsensors=disabled -Dlibunwind=disabled \
    -Dvulkan-drivers=amd -Dgallium-drivers=zink \
    -Dopengl=true -Dgles1=enabled -Dgles2=enabled \
    -Degl=enabled -Dglx=disabled -Dgbm=disabled -Dglvnd=disabled \
    -Dvideo-codecs= -Dllvm=disabled -Dxmlconfig=disabled -Dbuildtype=release \
    -Dplatforms=console -Dzlib=enabled -Dshader-cache=enabled -Dforce_fallback_for=zlib \
    "-Dradv-build-id=${BUILD_ID}" ) || die "meson setup failed"
cp "${CROSSFILE}" "${BUILD}/.orbsdk-cross.ini"; cp "${COMMONCFG}" "${BUILD}/.orbsdk-common.cfg"

grep -q 'Checking for function "sysconf" : YES' "${BUILD}/meson-logs/meson-log.txt" \
  || die "configure did not find sysconf; util/os_misc.c would fail with #error Unsupported *BSD"

# --- build -------------------------------------------------------------------------
# ⚠ Not `ninja -k 0 || true`, which is what the predecessor build does and why its exit status is
# meaningless. A failed target fails this script.
( cd "${ORBSDK_MESA_SRC}" && nix develop nixpkgs#mesa --command env ORBSDK_PORTLIBS="${CROSS}" ninja -C "${BUILD}" ) || die "build failed"

for a in src/amd/vulkan/libvulkan_radeon.a; do
  [[ -s ${BUILD}/${a} ]] || die "${a} was not produced"
done

# ⚠ Prove the headers of what was built, not of what was asked for: compile a probe with the
# compiler meson used for the driver and check sizeof(mode_t).
printf '#include <sys/types.h>\n_Static_assert(sizeof(mode_t) == 2, "mode_t is not the kernel'"'"'s");\n_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15s");\n' > "${WORK}/abi-probe.c"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" -fsyntax-only "${WORK}/abi-probe.c" || die "Mesa's compiler does not have the kernel's struct stat"

: > "${BUILD}/.orbsdk"

# --- install: mesa-ps's packaging project ---------------------------------------------------------
PKGB="${WORK}/portlib"
rm -rf "${PKGB}"
cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${ORBSDK_MESA_SRC}/build-support/orbis/portlib" -B "${PKGB}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" -DORBIS_MESA_BUILD="${BUILD}" >"${PKGB}.log" 2>&1 \
  || { tail -20 "${PKGB}.log" >&2; die "the portlib package did not configure"; }
cmake --install "${PKGB}" --prefix "${ORBSDK_PORTLIBS}" >>"${PKGB}.log" 2>&1 || { tail -20 "${PKGB}.log" >&2; die "install failed"; }
printf 'ok       %s libvulkan_radeon.a, installed into %s\n' "$(du -h "${BUILD}/src/amd/vulkan/libvulkan_radeon.a" | cut -f1)" "${ORBSDK_PORTLIBS}"

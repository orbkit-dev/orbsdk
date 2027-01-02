#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build Mesa (RADV, zink, EGL, GLES) on the sysroot and install it into the portlibs prefix. Run by
# tools/orbis-portlib.sh build orbis-mesa (decision-17, doc-13).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# meson builds into $ORBSDK_MESA_BUILD with mesa-ps's own options and orbsdk's cross file,
# <root>/bin/<target>.ini (ORB-13). mesa-ps's build-support/orbis/portlib then installs the archives, Mesa's headers and
# the OrbisMesa and ZLIB packages into $ORBSDK_PORTLIBS; it compiles nothing.
set -euo pipefail

# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) printf 'usage: orbis-mesa.sh\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

BUILD="${ORBSDK_MESA_BUILD}"
WORK="$(dirname "${BUILD}")"
CROSS="${WORK}/cross"

[[ -f ${ORBSDK_MESA_SRC}/meson.build ]]                 || incomplete "no Mesa tree at ${ORBSDK_MESA_SRC}"
[[ -x ${ORBSDK_LLVM_BIN}/clang ]]                        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
command -v nix >/dev/null                    || incomplete "nix is not on PATH; Mesa's host build tools come from nixpkgs#mesa"
# The setup below runs with nodownload, so a fresh checkout gets zlib here; the wrap file has its hash.
[[ -d ${ORBSDK_MESA_SRC}/subprojects/zlib-1.3.1 ]] \
  || ( cd "${ORBSDK_MESA_SRC}" && nix develop "${ORBSDK_NIXPKGS}#mesa" --command meson subprojects download zlib ) \
  || incomplete "meson could not download the zlib subproject"

mkdir -p "${CROSS}/lib/pkgconfig"

# --- the cross file: orbsdk's own, which names orbis-clang and nothing else (ORB-13) --------------
CROSSFILE="${ORBSDK_BIN}/${ORBSDK_TARGET}.ini"
COMMONCFG="${ORBSDK_BIN}/${ORBSDK_TARGET}-common.cfg"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot && -s ${CROSSFILE} ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
# Mesa sees no portlib: the target's pkg-config reads ORBSDK_PORTLIBS, pointed here at an empty prefix.

printf 'tree     %s (%s)\n' "${ORBSDK_MESA_SRC}" "$(git -C "${ORBSDK_MESA_SRC}" rev-parse --short HEAD)"
printf 'build    %s\n' "${BUILD}"

# --- configure: mesa-ps's own options ------------------------------------------------
BUILD_ID="$(printf 'orbsdk-%s-%s' "$(git -C "${ORBSDK_MESA_SRC}" rev-parse HEAD)" sysroot | orbsdk_sha256 | cut -c1-40)"
# meson --reconfigure keeps the link arguments of the cross file it was set up with; a changed cross
# file needs --wipe.
SETUP=()
if [[ -f ${BUILD}/build.ninja ]]; then
  if cmp -s "${CROSSFILE}" "${BUILD}/.orbsdk-cross.ini" && cmp -s "${COMMONCFG}" "${BUILD}/.orbsdk-common.cfg"; then
    SETUP=(--reconfigure); else SETUP=(--wipe); fi
fi

# Meson names a source by its path from the build directory. In the objects it is mesa/..., wherever the two directories are.
FROM="$(python3 -c 'import os, sys; print(os.path.relpath(*map(os.path.realpath, sys.argv[1:])))' "${ORBSDK_MESA_SRC}" "${BUILD}")"
MAP="-ffile-prefix-map=${FROM}/=mesa/"
( cd "${ORBSDK_MESA_SRC}" && nix develop "${ORBSDK_NIXPKGS}#mesa" --command env ORBSDK_PORTLIBS="${CROSS}" \
  meson setup "${BUILD}" ${SETUP[@]+"${SETUP[@]}"} --cross-file "${CROSSFILE}" \
    -Ddefault_library=static -Dwrap_mode=nodownload \
    -Dzstd=disabled -Dvalgrind=disabled -Dlmsensors=disabled -Dlibunwind=disabled \
    -Dvulkan-drivers=amd -Dgallium-drivers=zink \
    -Dopengl=true -Dgles1=enabled -Dgles2=enabled \
    -Degl=enabled -Dglx=disabled -Dgbm=disabled -Dglvnd=disabled \
    -Dvideo-codecs= -Dllvm=disabled -Dxmlconfig=disabled -Dbuildtype=release \
    -Dplatforms=console -Dzlib=enabled -Dshader-cache=enabled -Dforce_fallback_for=zlib \
    "-Dc_args=${MAP}" "-Dcpp_args=${MAP}" "-Dradv-build-id=${BUILD_ID}" ) || die "meson setup failed"
cp "${CROSSFILE}" "${BUILD}/.orbsdk-cross.ini"; cp "${COMMONCFG}" "${BUILD}/.orbsdk-common.cfg"

# --- build -------------------------------------------------------------------------
( cd "${ORBSDK_MESA_SRC}" && nix develop "${ORBSDK_NIXPKGS}#mesa" --command env ORBSDK_PORTLIBS="${CROSS}" ninja -C "${BUILD}" ) || die "build failed"

[[ -s ${BUILD}/src/amd/vulkan/libvulkan_radeon.a ]] || die "libvulkan_radeon.a was not produced"

# --- install: mesa-ps's packaging project ---------------------------------------------------------
PKGB="${WORK}/portlib"
rm -rf "${PKGB}"
cmake -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v ninja)" -S "${ORBSDK_MESA_SRC}/build-support/orbis/portlib" -B "${PKGB}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DORBIS_MESA_BUILD="${BUILD}" >"${PKGB}.log" 2>&1 \
  || { tail -20 "${PKGB}.log" >&2; die "the portlib package did not configure"; }
cmake --install "${PKGB}" --prefix "${ORBSDK_PORTLIBS}" >>"${PKGB}.log" 2>&1 || { tail -20 "${PKGB}.log" >&2; die "install failed"; }
python3 "${ORBSDK_ROOT}/scripts/notices.py" "${BUILD}" "mesa=${ORBSDK_MESA_SRC}" > "${ORBSDK_PORTLIBS}/share/licenses/orbis-mesa/NOTICES" \
  || die "no notices"
printf 'ok       %s libvulkan_radeon.a, installed into %s\n' "$(du -h "${BUILD}/src/amd/vulkan/libvulkan_radeon.a" | cut -f1)" "${ORBSDK_PORTLIBS}"

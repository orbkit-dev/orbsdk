#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build vkQuake for the console that ORBSDK_TARGET names, with upstream's meson files, from its sources at the pinned
# commit. The game's data is not in it: a person copies it to the console, see doc-47. VKQUAKE_DIR names another
# checkout, which is built as it is.
#
#   ports/vkquake/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
#
# --deploy copies the package, or the PlayStation 5's folder, to the console. TITLE_ID and TITLE name another title.
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
# shellcheck source=../../scripts/stale-build.sh
source "${ORBSDK_ROOT}/scripts/stale-build.sh"

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0; TAG=build; HOST="${ORBSDK_CONSOLE:-}"
TITLE_ID="${TITLE_ID:-ORBS10006}"; TITLE="${TITLE:-vkQuake}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
usage() { sed -n '9p' "$0" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag)    shift; TAG="${1:?--tag needs text}" ;;
    --host)   shift; HOST="${1:?--host needs an address}" ;;
    --jobs)   shift; JOBS="${1:?--jobs needs a number}" ;;
    *) usage ;;
  esac
  shift
done

T="${ORBSDK_TARGET}"; PORT="${ORBSDK_ROOT}/ports/vkquake"; WORK="${ORBSDK_WORK}/vkquake-${T}"
SRC="${VKQUAKE_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" vkquake)" || exit $?
[[ -f ${SRC}/Quake/quakedef.h ]] || incomplete "no vkQuake in ${SRC}"
for tool in meson ninja glslangValidator spirv-opt; do
  command -v "${tool}" >/dev/null || incomplete "${tool} is not on PATH"
done
for lib in orbis-mesa sdl2; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${lib}" >/dev/null \
    || incomplete "no current ${lib}; run tools/orbis-portlib.sh build ${lib}"
done
orbsdk_fresh_build_dir "${WORK}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

L="${WORK}/lib"; mkdir -p "${L}/pkgconfig"
# The names of Vulkan's functions, which a desktop has in libvulkan (doc-12).
VK="${ORBSDK_ROOT}/runtime/vkloader"; VULKAN_H="${ORBSDK_PORTLIBS}/include/vulkan/vulkan_core.h"
python3 "${VK}/gen.py" --header "${VULKAN_H}" --out "${L}/vkthunks.c"
for f in "${VK}/vkloader.c" "${L}/vkthunks.c" "${PORT}/launch.c"; do
  "${ORBSDK_BIN}/${T}-clang" -O2 -Wall -I"${ORBSDK_PORTLIBS}/include" -I"${VK}" -c "${f}" -o "${L}/$(basename "${f}" .c).o" \
    || die "$(basename "${f}") does not compile"
done
rm -f "${L}/libvulkan.a"; "${ORBSDK_BIN}/${T}-ar" rcs "${L}/libvulkan.a" "${L}/vkloader.o" "${L}/vkthunks.o"
cat > "${L}/pkgconfig/vulkan.pc" <<EOF
Name: vulkan
Description: the driver with its entry points
Version: 1.4.$(awk '/define VK_HEADER_VERSION /{print $3}' "${VULKAN_H}")
Requires: orbis-mesa-vulkan
Libs: -L${L} -lvulkan
EOF
# SDL2's own file asks for Mesa's OpenGL, which this program does not use.
sed -E -e "s|\\$\{pcfiledir\}/\.\./\.\.|${ORBSDK_PORTLIBS}|" -e '/^Requires:/d' -e 's/-Wl,-u,eglInitialize//' \
  "${ORBSDK_PORTLIBS}/lib/pkgconfig/sdl2.pc" > "${L}/pkgconfig/sdl2.pc"
# FreeBSD's stdio.h has getline for a program that asks for it. SDL looks for vkGetInstanceProcAddr with a weak
# reference, which does not take it out of an archive.
cat > "${WORK}/port.ini.new" <<EOF
# ${SRC}
[binaries]
pkg-config = ['env', 'PKG_CONFIG_PATH=', 'PKG_CONFIG_LIBDIR=${L}/pkgconfig:${ORBSDK_PORTLIBS}/lib/pkgconfig', 'pkg-config']
[built-in options]
c_args = ['-D_WITH_GETLINE']
c_link_args = ['${L}/launch.o', '-Wl,--wrap=main', '-Wl,-u,vkGetInstanceProcAddr']
EOF
if [[ ! -f ${WORK}/build/build.ninja ]] || ! cmp -s "${WORK}/port.ini.new" "${WORK}/port.ini"; then
  rm -rf "${WORK:?}/build"; mv "${WORK}/port.ini.new" "${WORK}/port.ini"
  meson setup "${WORK}/build" "${SRC}" --cross-file "${ORBSDK_BIN}/${T}.ini" --cross-file "${WORK}/port.ini" \
    -Dwerror=false -Ddebug=false -Duse_sdl3=disabled -Duse_curl=disabled > "${WORK}/configure.log" 2>&1 \
    || { tail -5 "${WORK}/configure.log" >&2; rm -rf "${WORK:?}/build"; die "configure failed; see ${WORK}/configure.log"; }
fi
rm -f "${WORK}/build/vkquake"   # launch.o and the libraries are not among its inputs
ninja -C "${WORK}/build" -j "${JOBS}" vkquake > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "build failed; see ${WORK}/make.log"; }

OUT="${WORK}/out"; rm -rf "${OUT:?}"; mkdir -p "${OUT}"
"${ORBSDK_BIN}/${T}-elf" build "${WORK}/build/vkquake" --oelf "${OUT}/vkquake.oelf" --eboot "${OUT}/eboot.bin" >/dev/null || die "no eboot.bin"
"${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${OUT}/eboot.bin" --out-dir "${OUT}" --title-id "${TITLE_ID}" --title "${TITLE}" \
  --content-label VKQUAKE000000000 --icon "${PORT}/icon0.png" | sed -nE 's/^(pkg|app): /ok       /p'
(( DEPLOY )) || exit 0
if [[ ${T} == prospero ]]; then
  "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
else
  "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${OUT}/IV0000-${TITLE_ID}_00-VKQUAKE000000000.pkg" \
    --name "vkquake-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" --host "${HOST}" || die "deploy failed"
fi

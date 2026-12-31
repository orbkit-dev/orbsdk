#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build RetroArch for the console that ORBSDK_TARGET names, with upstream's own configure and make. The sources are
# upstream's at the pinned commit with the patches beside this script. Cores are not built here. RETROARCH_DIR names
# another checkout, which is built as it is.
#
#   ports/retroarch/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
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
TITLE_ID="${TITLE_ID:-ORBS10001}"; TITLE="${TITLE:-RetroArch}"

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

PORT="${ORBSDK_ROOT}/ports/retroarch"; WORK="${ORBSDK_WORK}/retroarch-${ORBSDK_TARGET}"; T="${ORBSDK_TARGET}"
SRC="${RETROARCH_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" retroarch)" || exit $?
[[ -f ${SRC}/retroarch.c ]] || incomplete "no RetroArch in ${SRC}"
for lib in orbis-mesa sdl2; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${lib}" >/dev/null \
    || incomplete "no current ${lib}; run tools/orbis-portlib.sh build ${lib}"
done
orbsdk_fresh_build_dir "${WORK}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${T}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

# RetroArch builds in its source directory, so it gets a copy. rsync keeps what did not change.
B="${WORK}/src"; L="${WORK}/lib"; mkdir -p "${B}" "${L}"
rsync -a --exclude .git "${SRC}/" "${B}/"
export PATH="${ORBSDK_BIN}:${PATH}"
export PKG_CONFIG_LIBDIR="${ORBSDK_PORTLIBS}/lib/pkgconfig"
CC="${T}-clang"; INCLUDE="-I${ORBSDK_PORTLIBS}/include"

# The names of Vulkan's and OpenGL's functions, which a desktop has in libvulkan and libGL (doc-12).
VK="${ORBSDK_ROOT}/runtime/vkloader"
python3 "${VK}/gen.py" --header "${ORBSDK_PORTLIBS}/include/vulkan/vulkan_core.h" --out "${L}/vkthunks.c"
for f in "${VK}/vkloader.c" "${L}/vkthunks.c" "${PORT}/gl.c" "${PORT}/launch.c"; do
  "${CC}" -O2 -Wall "${INCLUDE}" -I"${VK}" -c "${f}" -o "${L}/$(basename "${f}" .c).o" || die "$(basename "${f}") does not compile"
done
rm -f "${L}/libvulkan.a" "${L}/libGL.a"
"${T}-ar" rcs "${L}/libvulkan.a" "${L}/vkloader.o" "${L}/vkthunks.o"
"${T}-ar" rcs "${L}/libGL.a" "${L}/gl.o"

# Upstream has code for another SDK under ORBIS. With OS=BSD and without that macro it is a program for FreeBSD.
export OS=BSD CFLAGS="-O2 -U__ORBIS__ -UORBIS ${INCLUDE}" CXXFLAGS="-O2 -U__ORBIS__ -UORBIS ${INCLUDE}"
LDFLAGS="-L${L} -L${ORBSDK_PORTLIBS}/lib $("${T}-pkg-config" --libs orbis-mesa-vulkan)"; export LDFLAGS
OPTIONS=(--host="${T}" --enable-sdl2 --enable-vulkan --enable-networking)
# SDL2 has OpenGL on the PlayStation 4 only.
GL=enable; [[ ${T} == orbis ]] || GL=disable
OPTIONS+=("--${GL}-opengl" "--${GL}-opengl_core")
for o in sdl qt x11 wayland egl opengl1 vulkan_display vulkan_custom_driver oss v4l2 cdrom ffmpeg discord game_ai; do
  OPTIONS+=("--disable-${o}")
done
CONFIGURED="${OPTIONS[*]} ${CFLAGS} ${LDFLAGS} $(cd "${ORBSDK_PORTLIBS}/lib/pkgconfig" && printf '%s ' *.pc)"
if [[ ! -f ${B}/config.mk || $(cat "${WORK}/configured" 2>/dev/null) != "${CONFIGURED}" ]]; then
  (cd "${B}" && ./configure "${OPTIONS[@]}") > "${WORK}/configure.log" 2>&1 \
    || { tail -5 "${WORK}/configure.log" >&2; die "configure failed; see ${WORK}/configure.log"; }
  printf '%s\n' "${CONFIGURED}" > "${WORK}/configured"
fi
ELF="${B}/retroarch"; rm -f "${ELF}"
# SDL looks for vkGetInstanceProcAddr with a weak reference, which does not take it out of an archive.
make -C "${B}" -j"${JOBS}" \
  LDFLAGS="${LDFLAGS} ${L}/launch.o -Wl,--wrap=main -Wl,-u,vkGetInstanceProcAddr -lvulkan" > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "make failed; see ${WORK}/make.log"; }

OUT="${WORK}/out"; rm -rf "${OUT:?}"; mkdir -p "${OUT}"
"${T}-elf" build "${ELF}" --oelf "${OUT}/retroarch.oelf" --eboot "${OUT}/eboot.bin" >/dev/null || die "no eboot.bin"
"${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${OUT}/eboot.bin" --out-dir "${OUT}" --title-id "${TITLE_ID}" --title "${TITLE}" \
  --content-label RETROARCH0000000 --icon "${PORT}/icon0.png" | sed -nE 's/^(pkg|app): /ok       /p'
(( DEPLOY )) || exit 0
if [[ ${T} == prospero ]]; then
  "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
else
  "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${OUT}/IV0000-${TITLE_ID}_00-RETROARCH0000000.pkg" \
    --name "retroarch-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" --host "${HOST}" || die "deploy failed"
fi

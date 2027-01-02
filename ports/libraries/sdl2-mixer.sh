#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build SDL2_mixer from upstream's release archive and install it into the portlibs prefix. Run by
# tools/orbis-portlib.sh build sdl2-mixer. The formats are those that its own sources can read (doc-48).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }

SRC="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" sdl2-mixer)" || exit $?
BUILD="${ORBSDK_WORK}/orbsdk-sdl2-mixer"
OPTIONS=(-DSDL2MIXER_VENDORED=OFF -DSDL2MIXER_DEPS_SHARED=OFF -DSDL2MIXER_VORBIS=STB)
for o in MP3_MINIMP3 FLAC_DRFLAC MIDI_TIMIDITY WAVE; do OPTIONS+=("-DSDL2MIXER_${o}=ON"); done
for o in CMD FLAC_LIBFLAC GME MIDI_FLUIDSYNTH MOD MP3_MPG123 OPUS SAMPLES WAVPACK; do OPTIONS+=("-DSDL2MIXER_${o}=OFF"); done
cmake -G Ninja -S "${SRC}" -B "${BUILD}" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${ORBSDK_PORTLIBS}" -DBUILD_SHARED_LIBS=OFF "${OPTIONS[@]}" || die "configure failed"
cmake --build "${BUILD}" || die "build failed"
cmake --install "${BUILD}" || die "install failed"

# Upstream's install has only its own licence.
LIC="${ORBSDK_PORTLIBS}/share/licenses/SDL2_mixer"; mkdir -p "${LIC}"
cp "${SRC}/src/codecs/dr_libs/LICENSE" "${LIC}/LICENSE.dr_libs"
cp "${SRC}/src/codecs/minimp3/LICENSE" "${LIC}/LICENSE.minimp3"
cp "${SRC}/src/codecs/timidity/COPYING" "${LIC}/LICENSE.timidity"
python3 "${ORBSDK_ROOT}/scripts/notices.py" "${BUILD}" "SDL2_mixer=${SRC}" > "${LIC}/NOTICES" || die "no notices"

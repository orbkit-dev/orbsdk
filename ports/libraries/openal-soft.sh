#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build OpenAL Soft from upstream's archive and install it into the portlibs prefix. Run by
# tools/orbis-portlib.sh build openal-soft.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }

# Upstream's archive is called 1.24.3.tar.gz, so the directory of the sources gets its name here.
recipe() { sed -n "s/^$1: *//p" "${ORBSDK_ROOT}/ports/libraries/openal-soft.recipe"; }
VERSION="$(recipe version)"; URL="$(recipe upstream)"; SHA256="$(recipe upstream-sha256)"
SRC="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" "openal-soft-${VERSION}" "${URL}" "${SHA256}")" || exit $?
BUILD="${ORBSDK_WORK}/orbsdk-openal-soft"
OPTIONS=(-DLIBTYPE=STATIC -DALSOFT_BACKEND_SDL2=ON -DALSOFT_REQUIRE_SDL2=ON)
for o in WAVE OSS SNDIO PULSEAUDIO PIPEWIRE JACK PORTAUDIO; do OPTIONS+=("-DALSOFT_BACKEND_${o}=OFF"); done
for o in DLOPEN UTILS EXAMPLES UPDATE_BUILD_VERSION; do OPTIONS+=("-DALSOFT_${o}=OFF"); done
# Its sources use free() without the header that declares it.
cmake -G Ninja -S "${SRC}" -B "${BUILD}" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${ORBSDK_PORTLIBS}" "-DCMAKE_CXX_FLAGS=-include stdlib.h" "${OPTIONS[@]}" || die "configure failed"
cmake --build "${BUILD}" || die "build failed"
cmake --install "${BUILD}" || die "install failed"

LIC="${ORBSDK_PORTLIBS}/share/licenses/openal-soft"; mkdir -p "${LIC}"
cp "${SRC}/COPYING" "${SRC}/LICENSE-pffft" "${LIC}/"
python3 "${ORBSDK_ROOT}/scripts/notices.py" "${BUILD}" "openal-soft=${SRC}" > "${LIC}/NOTICES" || die "no notices"

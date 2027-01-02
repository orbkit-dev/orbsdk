#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Fetch FreeType, build it on the sysroot, and install it into the portlibs prefix. Run by
# tools/orbis-portlib.sh build freetype (decision-28, decision-17, doc-13).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# FreeType needs no change, so its source is upstream's release archive.
set -euo pipefail

# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) printf 'usage: freetype.sh\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die()        { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

RECIPE="${ORBSDK_ROOT}/ports/libraries/freetype.recipe"
VERSION="$(sed -n 's/^version: *//p' "${RECIPE}")"
BUILD="${ORBSDK_WORK}/orbsdk-freetype"

# --- what must already be there ---------------------------------------------------------------------

[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
command -v cmake >/dev/null                || incomplete "cmake is not on PATH"
command -v ninja >/dev/null                || incomplete "ninja is not on PATH"
[[ -s ${ORBSDK_PORTLIBS}/lib/libz.a && -f ${ORBSDK_PORTLIBS}/include/zlib.h ]] \
  || incomplete "no zlib in ${ORBSDK_PORTLIBS}; run tools/orbis-portlib.sh build zlib"

SRC="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" freetype)" || exit $?

# --- configure --------------------------------------------------------------------------------------

# Every optional dependency is named: CMake would otherwise find the host's.
printf 'freetype %s -> %s\n' "${VERSION}" "${ORBSDK_PORTLIBS}"
cmake -G Ninja -S "${SRC}" -B "${BUILD}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DFT_REQUIRE_ZLIB=TRUE \
  -DFT_DISABLE_BZIP2=TRUE \
  -DFT_DISABLE_PNG=TRUE \
  -DFT_DISABLE_HARFBUZZ=TRUE \
  -DFT_DISABLE_BROTLI=TRUE \
  || die "configure failed"

cmake --build "${BUILD}" || die "build failed"
cmake --install "${BUILD}" --prefix "${ORBSDK_PORTLIBS}" || die "install failed"

# --- the licence, which FreeType's own install does not stage ---------------------------------------

# FreeType's install has no licence text. Its licence is a choice of two, so all three files go in. decision-28.
LIC="${ORBSDK_PORTLIBS}/share/licenses/freetype"
mkdir -p "${LIC}"
for f in LICENSE.TXT docs/FTL.TXT docs/GPLv2.TXT; do
  [[ -f ${SRC}/${f} ]] || die "${f} is not in the FreeType tree; the licence cannot be staged"
  cp "${SRC}/${f}" "${LIC}/$(basename "${f}")"
done
python3 "${ORBSDK_ROOT}/scripts/notices.py" "${BUILD}" "freetype=${SRC}" > "${LIC}/NOTICES" || die "no notices"

# --- and check what was installed, not what was asked for -------------------------------------------

H="${ORBSDK_PORTLIBS}/include/freetype2/freetype/freetype.h"
[[ -f ${H} ]] || die "no ${H} after install"
# The version in freetype2.pc is libtool's, not the release's.
GOT="$(awk '/^#define FREETYPE_MAJOR/{a=$3} /^#define FREETYPE_MINOR/{b=$3} /^#define FREETYPE_PATCH/{c=$3} END{printf "%s.%s.%s", a, b, c}' "${H}")"
[[ ${GOT} == "${VERSION}" ]] || die "the installed headers say FreeType ${GOT}, this script fetched ${VERSION}"

A="${ORBSDK_PORTLIBS}/lib/libfreetype.a"
[[ -s ${A} ]] || die "no libfreetype.a in the prefix"

printf 'ok       FreeType %s, %s, licence in share/licenses/freetype\n' "${GOT}" "$(du -h "${A}" | cut -f1)"

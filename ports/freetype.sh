#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Fetch FreeType, build it on the sysroot, and install it into the portlibs prefix. Run by
# tools/orbis-portlib.sh build freetype (decision-28, decision-17, doc-13).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# ⚠ THIS IS THE FIRST PORTLIB THAT FETCHES ITS OWN SOURCE. Mesa and SDL2 build from sibling
# checkouts this project maintains (mesa-ps4, SDL2), and zlib rides along inside Mesa's wrap. There
# is no orbis-ports FreeType fork and nothing here needs one: FreeType builds on this sysroot
# unpatched. So the source arrives the way the pinned LLVM and FreeBSD do — a tarball, a recorded
# sha256, and an extraction under ORBIS_CACHE that no repository sees.
set -euo pipefail

# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) printf 'usage: freetype.sh\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die()        { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

# The version and its hash live here rather than in the recipe, because this script is what verifies
# them; ports/freetype.recipe names the same version and orbis-portlib.sh check compares the two.
VERSION=2.14.3
SHA256=36bc4f1cc413335368ee656c42afca65c5a3987e8768cc28cf11ba775e785a5f
TARBALL="freetype-${VERSION}.tar.xz"
URL="https://download.savannah.gnu.org/releases/freetype/${TARBALL}"

SRC="${ORBSDK_CACHE}/src/freetype-${VERSION}"
BUILD="${ORBSDK_WORK}/orbsdk-freetype"

if   command -v sha256sum >/dev/null 2>&1; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum    >/dev/null 2>&1; then sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else incomplete "neither sha256sum nor shasum is available; cannot verify a download"
fi

# --- what must already be there ---------------------------------------------------------------------

[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
command -v cmake >/dev/null                || incomplete "cmake is not on PATH"
command -v ninja >/dev/null                || incomplete "ninja is not on PATH"
# zlib is a portlib and FreeType is configured to require it, so the ordering is real: freetype.recipe
# declares `depends: zlib` and orbis-portlib.sh builds that first. A missing one here means the
# dependency was bypassed, not that zlib is optional.
[[ -s ${ORBSDK_PORTLIBS}/lib/libz.a && -f ${ORBSDK_PORTLIBS}/include/zlib.h ]] \
  || incomplete "no zlib in ${ORBSDK_PORTLIBS}; run tools/orbis-portlib.sh build zlib"

# --- fetch ------------------------------------------------------------------------------------------

fetch() {
  local dl="${ORBSDK_CACHE}/downloads/${TARBALL}" stage top got
  if [[ -f ${SRC}/CMakeLists.txt ]]; then printf 'have     %s\n' "${SRC}"; return 0; fi

  mkdir -p "${ORBSDK_CACHE}/downloads"
  if [[ -e ${dl} ]] && got="$(sha256 "${dl}")" && [[ ${got} == "${SHA256}" ]]; then
    printf 'have     %s (cached archive)\n' "${TARBALL}"
  else
    printf 'fetch    %s\n' "${URL}"
    curl --fail --location --retry 3 --output "${dl}.part" "${URL}" || die "download failed"
    mv "${dl}.part" "${dl}"
    got="$(sha256 "${dl}")"
    [[ ${got} == "${SHA256}" ]] || die "checksum mismatch for ${TARBALL}
  expected ${SHA256}
  got      ${got}
The file is left at ${dl} for inspection. Delete it to retry."
  fi

  # Re-root on a file the archive must contain rather than trusting --strip-components, the same way
  # scripts/fetch-llvm.sh does.
  printf 'unpack   %s\n' "${TARBALL}"
  mkdir -p "${ORBSDK_CACHE}/src"
  stage="$(mktemp -d "${ORBSDK_CACHE}/.ft-stage.XXXXXX")"
  trap 'rm -rf "${stage}"' RETURN
  tar -xf "${dl}" -C "${stage}"
  top="$(find "${stage}" -mindepth 1 -maxdepth 1)"
  [[ $(printf '%s\n' "${top}" | wc -l) -eq 1 ]] || die "${TARBALL} has more than one top-level entry"
  [[ -f ${top}/CMakeLists.txt && -f ${top}/LICENSE.TXT ]] || die "${TARBALL} is not a FreeType release tree"
  rm -rf "${SRC}"
  mv "${top}" "${SRC}"
  printf 'ok       %s\n' "${SRC}"
}

fetch

# --- configure --------------------------------------------------------------------------------------

# ⚠ EVERY OPTIONAL DEPENDENCY IS NAMED, none left to discovery. FreeType's CMake searches the host
# for bzip2, libpng, harfbuzz and brotli when they are neither required nor disabled, and a host hit
# would be a macOS library in a PS4 archive. zlib is REQUIRED so that a missing portlib fails the
# configure instead of quietly dropping gzip-compressed font support.
printf 'freetype %s -> %s\n' "${VERSION}" "${ORBSDK_PORTLIBS}"
cmake -G Ninja -S "${SRC}" -B "${BUILD}" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" \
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

# ⚠ THIS IS THE OBLIGATION ORB-89 EXISTS FOR, and CMake does not meet it: FreeType's CMakeLists names
# LICENSE.TXT only as CPACK_RESOURCE_FILE_LICENSE, so `cmake --install` copies no licence text at all.
# Staging it here is what makes the portlib compliant by construction, and freetype.recipe lists all
# three files under `provides:` so that orbis-portlib.sh check fails if a future version moves them.
#
# All three, because FreeType is dual-licensed and the choice belongs to whoever redistributes:
# LICENSE.TXT states the choice, FTL.TXT is the FreeType Project License and GPLv2.TXT the other arm.
LIC="${ORBSDK_PORTLIBS}/share/licenses/freetype"
mkdir -p "${LIC}"
for f in LICENSE.TXT docs/FTL.TXT docs/GPLv2.TXT; do
  [[ -f ${SRC}/${f} ]] || die "${f} is not in the FreeType tree; the licence cannot be staged"
  cp "${SRC}/${f}" "${LIC}/$(basename "${f}")"
done

# --- and check what was installed, not what was asked for -------------------------------------------

H="${ORBSDK_PORTLIBS}/include/freetype2/freetype/freetype.h"
[[ -f ${H} ]] || die "no ${H} after install"
# ⚠ The version is read out of the installed header because freetype2.pc CANNOT answer it: its
# Version field is the libtool triple (current.revision.age), not the release. That is why
# freetype.recipe carries no `version-from:` — there is no file in the prefix whose `Version:' line
# says 2.14.3, and a check against the .pc would compare the recipe to the wrong number.
GOT="$(awk '/^#define FREETYPE_MAJOR/{a=$3} /^#define FREETYPE_MINOR/{b=$3} /^#define FREETYPE_PATCH/{c=$3} END{printf "%s.%s.%s", a, b, c}' "${H}")"
[[ ${GOT} == "${VERSION}" ]] || die "the installed headers say FreeType ${GOT}, this script fetched ${VERSION}"

A="${ORBSDK_PORTLIBS}/lib/libfreetype.a"
[[ -s ${A} ]] || die "no libfreetype.a in the prefix"
# A PS4 archive, not a host one: the same question ports/orbis-mesa.sh asks of Mesa's objects.
"${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${A}" >/dev/null 2>&1 || die "libfreetype.a is not readable by the pinned llvm-nm"
file "${A}" | grep -qi 'archive' || die "libfreetype.a is not an archive"

printf 'ok       FreeType %s, %s, licence in share/licenses/freetype\n' "${GOT}" "$(du -h "${A}" | cut -f1)"

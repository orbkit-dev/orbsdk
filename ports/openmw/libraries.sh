#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the libraries that only OpenMW uses into a prefix of its own, for the console that ORBSDK_TARGET names, and print
# the prefix. It is built once for each sysroot and version of this file. See doc-51.
#
#   ports/openmw/libraries.sh <OpenMW's sources> [--jobs N]
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
usage() { sed -n '8p' "$0" >&2; exit 2; }
[[ $# -ge 1 && -d $1 ]] || usage
OPENMW="$1"; shift
JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
[[ $# -eq 0 ]] || { [[ $# -eq 2 && $1 == --jobs ]] || usage; JOBS="$2"; }

# name, archive, SHA-256, licence files. Where OpenMW pins a version in extern/CMakeLists.txt, it is that version.
# Bullet's archive is named by its commit, because upstream's repository no longer has the tag.
libraries() { cat <<'LIST'
lz4-1.10.0 https://github.com/lz4/lz4/releases/download/v1.10.0/lz4-1.10.0.tar.gz 537512904744b35e232912055ccf8ec66d768639ff3abe5788d90d792ec5f48b lib/LICENSE
lua-5.1.5 https://www.lua.org/ftp/lua-5.1.5.tar.gz 2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333 COPYRIGHT
sqlite-3.41.1 https://www.sqlite.org/2023/sqlite-autoconf-3410100.tar.gz 4dadfbeab9f8e16c695d4fbbc51c16b2f77fb97ff4c1c3d139919dfc038c9e33
libpng-1.6.50 https://github.com/pnggroup/libpng/archive/refs/tags/v1.6.50.tar.gz 71158e53cfdf2877bc99bcab33641d78df3f48e6e0daad030afe9cb8c031aa46 LICENSE
libjpeg-turbo-3.1.1 https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.1.1/libjpeg-turbo-3.1.1.tar.gz aadc97ea91f6ef078b0ae3a62bba69e008d9a7db19b34e4ac973b19b71b4217c LICENSE.md
yaml-cpp-c2680200 https://github.com/jbeder/yaml-cpp/archive/c2680200486572baf8221ba052ef50b58ecd816e.tar.gz 7580fa585098e249d80dd6aae3efb6e48e80b5b1541109b7a708354c568443b1 LICENSE
recastnavigation-03259f32 https://github.com/OpenMW/recastnavigation/archive/03259f3287ff8330f0d66fcd98d022edddffaa97.tar.gz 6ecd4f0ff7153efde864cb993685039eadac94c2a17250f7272b21c96cee300a License.txt
bullet-3.25 https://github.com/bulletphysics/bullet3/archive/2c204c49e56ed15ec5fcfa71d199ab6d6570b3f5.tar.gz 5c7f8079a9d1f5751f932ac8aa11de37bfe8dc14f0a27920c095ec87b2e5451d LICENSE.txt
boost-1.88.0 https://github.com/boostorg/boost/releases/download/boost-1.88.0/boost-1.88.0-cmake.tar.xz f48b48390380cfb94a629872346e3a81370dc498896f16019ade727ab72eb1ec LICENSE_1_0.txt
icu-70.1 https://github.com/unicode-org/icu/releases/download/release-70-1/icu4c-70_1-src.tgz 8d205428c17bf13bb535300669ed28b338a157b1c01ae66d31d0d3e2d47c3fd5 LICENSE
ffmpeg-7.1.1 https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz 733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1 COPYING.LGPLv2.1
mygui-3.4.3 https://github.com/MyGUI/mygui/archive/refs/tags/MyGUI3.4.3.tar.gz 33c91b531993047e77cace36d6fea73634b8c17bd0ed193d4cd12ac7c6328abd COPYING.MIT
osg-e568aace https://github.com/OpenMW/osg/archive/e568aace1e62de021df9955c62429cbe55516fd3.tar.gz 03f14ebb0a4ff34c41128aa2a2ecef90e0276b19c94811fb24eb110a59139ff3 LICENSE.txt
LIST
}

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ -f ${OPENMW}/extern/icufilters.json ]] || incomplete "no OpenMW in ${OPENMW}"
for t in cmake ninja make python3 cc c++; do command -v "${t}" >/dev/null || incomplete "${t} is not on PATH"; done
for p in orbis-mesa sdl2 openal-soft zlib freetype; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${p}" >/dev/null || incomplete "no current ${p}; run tools/orbis-portlib.sh build ${p}"
done

PATCHES="${ORBSDK_ROOT}/ports/openmw/patches"
KEY="$( { cat "$0" "${ORBSDK_SYSROOT}/.orbsdk-abi" "${OPENMW}/extern/icufilters.json" "${PATCHES}"/*/*; printf '%s\n' "${ORBSDK_SYSROOT}"; } \
  | git hash-object --stdin | cut -c1-12)"
WORK="${ORBSDK_WORK}/openmw-libraries-${ORBSDK_TARGET}"; PREFIX="${WORK}/prefix"; LOGS="${WORK}/logs"
if [[ $(cat "${WORK}/.key" 2>/dev/null || true) != "${KEY}" ]]; then rm -rf "${WORK:?}"; fi
mkdir -p "${PREFIX}/lib" "${PREFIX}/include" "${LOGS}"
printf '%s\n' "${KEY}" > "${WORK}/.key"

CC="${ORBSDK_BIN}/${ORBSDK_TARGET}-clang"; AR="${ORBSDK_LLVM_BIN}/llvm-ar"; RANLIB="${ORBSDK_LLVM_BIN}/llvm-ranlib"

# with_cmake <directory of the CMakeLists.txt> <options>...
with_cmake() {
  local src="$1"; shift
  cmake -G Ninja -S "${src}" -B "${BUILD}" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release \
    -DORBSDK_EXTRA_PREFIXES="${PREFIX}" -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "$@" \
    && cmake --build "${BUILD}" -j "${J}" && cmake --install "${BUILD}"
}
# patched <series>: a copy of the sources with our patches
patched() {
  [[ -d ${BUILD}-src ]] || { cp -R "${SRC}" "${BUILD}-src.new" \
    && GIT_CEILING_DIRECTORIES="${WORK}" "${ORBSDK_ROOT}/tools/orbis-patch.sh" apply "openmw/$1" "${BUILD}-src.new" \
    && mv "${BUILD}-src.new" "${BUILD}-src"; } && SRC="${BUILD}-src"
}

build_lz4() { with_cmake "${SRC}/build/cmake" -DLZ4_BUILD_CLI=OFF -DLZ4_BUILD_LEGACY_LZ4C=OFF -DBUILD_STATIC_LIBS=ON; }
build_lua() {
  local f objects=(); mkdir -p "${BUILD}"
  for f in "${SRC}"/src/*.c; do
    case "${f##*/}" in lua.c|luac.c|print.c) continue ;; esac
    objects+=("${BUILD}/$(basename "${f}" .c).o"); "${CC}" -O2 -c "${f}" -o "${objects[${#objects[@]}-1]}" || return 1
  done
  "${AR}" rcs "${PREFIX}/lib/liblua.a" "${objects[@]}" && cp "${SRC}"/src/{lua,luaconf,lualib,lauxlib}.h "${PREFIX}/include/"
}
build_sqlite() {
  mkdir -p "${BUILD}"
  "${CC}" -O2 -DSQLITE_OMIT_LOAD_EXTENSION -c "${SRC}/sqlite3.c" -o "${BUILD}/sqlite3.o" \
    && "${AR}" rcs "${PREFIX}/lib/libsqlite3.a" "${BUILD}/sqlite3.o" && cp "${SRC}/sqlite3.h" "${PREFIX}/include/"
}
build_libpng() { with_cmake "${SRC}" -DPNG_SHARED=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF; }
build_libjpeg() { with_cmake "${SRC}" -DENABLE_SHARED=OFF -DWITH_TURBOJPEG=OFF -DWITH_SIMD=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF; }
build_yaml() { with_cmake "${SRC}" -DYAML_BUILD_SHARED_LIBS=OFF -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF; }
build_recastnavigation() { with_cmake "${SRC}" -DRECASTNAVIGATION_DEMO=OFF -DRECASTNAVIGATION_TESTS=OFF -DRECASTNAVIGATION_EXAMPLES=OFF; }
build_bullet() {
  local o options=()
  for o in BULLET3 EXTRAS OPENGL3_DEMOS UNIT_TESTS BULLET2_DEMOS CLSOCKET ENET CPU_DEMOS EGL; do options+=("-DBUILD_${o}=OFF"); done
  with_cmake "${SRC}" "${options[@]}" -DUSE_DOUBLE_PRECISION=ON -DBULLET2_MULTITHREADING=ON -DINSTALL_LIBS=ON
}
build_boost() {
  with_cmake "${SRC}" "-DBOOST_INCLUDE_LIBRARIES=iostreams;program_options;geometry" -DBOOST_IOSTREAMS_ENABLE_BZIP2=OFF \
    -DBOOST_IOSTREAMS_ENABLE_LZMA=OFF -DBOOST_IOSTREAMS_ENABLE_ZSTD=OFF
}
# ICU makes its data with its own tools, so it is built for this computer first.
build_icu() {
  local common=(--enable-static --disable-shared --disable-tests --disable-samples --disable-icuio --disable-extras)
  mkdir -p "${BUILD}-host" "${BUILD}"
  (cd "${BUILD}-host" && CC=cc CXX=c++ "${SRC}/source/configure" "${common[@]}" && make -j "${J}") || return 1
  (cd "${BUILD}" && ICU_DATA_FILTER_FILE="${OPENMW}/extern/icufilters.json" CC="${CC}" CXX="${CC}++" AR="${AR}" RANLIB="${RANLIB}" \
      "${SRC}/source/configure" --host=x86_64-unknown-freebsd --with-cross-build="${BUILD}-host" --prefix="${PREFIX}" \
      "${common[@]}" --disable-tools --with-data-packaging=static && make -j "${J}" && make install)
}
# Only the formats of the game's sound, music and films.
build_ffmpeg() {
  mkdir -p "${BUILD}" && cd "${BUILD}" || return 1
  "${SRC}/configure" --prefix="${PREFIX}" --enable-cross-compile --target-os=freebsd --arch=x86_64 --cc="${CC}" --cxx="${CC}++" \
    --ld="${CC}" --ar="${AR}" --ranlib="${RANLIB}" --nm="${ORBSDK_LLVM_BIN}/llvm-nm" --strip="${ORBSDK_LLVM_BIN}/llvm-strip" \
    --disable-everything --disable-programs --disable-doc --disable-network --disable-autodetect --disable-avdevice \
    --disable-avfilter --disable-shared --enable-static --disable-debug --enable-protocol=file \
    --enable-decoder=mp3,mp3float,bink,binkaudio_dct,binkaudio_rdft,pcm_s16le,pcm_u8,adpcm_ima_wav,adpcm_ms,vorbis,flac,opus \
    --enable-demuxer=mp3,wav,bink,ogg,flac --enable-parser=mpegaudio,vorbis,flac,opus && make -j "${J}" && make install
}
build_mygui() {
  patched mygui && with_cmake "${SRC}" -DMYGUI_STATIC=ON -DMYGUI_RENDERSYSTEM=1 -DMYGUI_DISABLE_PLUGINS=TRUE -DMYGUI_BUILD_DEMOS=OFF \
    -DMYGUI_BUILD_PLUGINS=OFF -DMYGUI_BUILD_TOOLS=OFF -DMYGUI_DONT_USE_OBSOLETE=ON
}
build_osg() {
  local o options=()
  for o in BMP DDS FREETYPE JPEG KTX OSG PNG TGA; do options+=("-DBUILD_OSG_PLUGIN_${o}=ON"); done
  for o in MATRIX PLANE QUAT; do options+=("-DOSG_USE_FLOAT_${o}=OFF"); done
  patched osg && with_cmake "${SRC}" -DUNIX=ON -DBUILD_OSG_APPLICATIONS=OFF -DBUILD_OSG_DEPRECATED_SERIALIZERS=OFF \
    -DBUILD_OSG_PLUGINS_BY_DEFAULT=OFF "${options[@]}" -DOPENGL_PROFILE=GL2 -DDYNAMIC_OPENTHREADS=OFF -DDYNAMIC_OPENSCENEGRAPH=OFF \
    -DOSG_WINDOWING_SYSTEM=None
}

one() { # <name> <archive> <sha256> [licence file]...
  local name="$1" SRC BUILD="${WORK}/$1" f; local function="build_${name%%-*}"
  [[ ! -f ${WORK}/.done-${name} ]] || return 0
  { SRC="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" "$1" "$2" "$3")" && "${function}"; } > "${LOGS}/${name}.log" 2>&1 \
    || { grep -E 'error:|Error|FAILED' "${LOGS}/${name}.log" | head -5 >&2; printf 'FAILED  %s; see %s\n' "${name}" "${LOGS}/${name}.log" >&2; return 1; }
  mkdir -p "${PREFIX}/share/licenses/${name}"
  for f in "${@:4}"; do cp "${SRC}/${f}" "${PREFIX}/share/licenses/${name}/" || return 1; done
  touch "${WORK}/.done-${name}"; printf 'ok       %s\n' "${name}" >&2
}

# All at once, except OpenSceneGraph, which needs libpng and libjpeg.
J=$(( JOBS / 4 > 1 ? JOBS / 4 : 1 )); pids=(); rc=0
while read -r line; do
  read -r -a field <<<"${line}"
  if [[ ${field[0]} == osg-* ]]; then last=("${field[@]}"); else one "${field[@]}" & pids+=("$!"); fi
done < <(libraries)
for p in "${pids[@]}"; do wait "${p}" || rc=1; done
(( rc == 0 )) || die "not every library was built"
J="${JOBS}"; one "${last[@]}" || die "not every library was built"
printf '%s\n' "${PREFIX}"

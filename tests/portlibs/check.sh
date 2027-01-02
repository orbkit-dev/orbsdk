#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The portlibs prefix matches its recipes, a stale ABI stamp stops a consumer's configure, and the
# sysroot answers for nothing the prefix provides. decision-17, decision-26, ORB-46, ORB-74.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ -d ${ORBSDK_PORTLIBS} ]] || incomplete "no portlibs; run tools/orbis-portlib.sh build --all"

# 1. The real prefix.
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check --all >/dev/null || die "tools/orbis-portlib.sh check --all"
printf 'ok       %s matches every recipe\n' "${ORBSDK_PORTLIBS}"

# 1a. No portlib defines a C11 thread function: the program would get it in place of the SDK's, whose
# <threads.h> has other constants (doc-13, orb-misc.12). The names are those libstdthreads.a defines.
defined() { "${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only --extern-only "$1" 2>/dev/null | awk 'NF == 3 {print $3}' | sort -u; }
c11="$(defined "${ORBSDK_SYSROOT}/usr/lib/libstdthreads.a")"
grep -qx mtx_init <<<"${c11}" || die "libstdthreads.a does not define mtx_init, so the next check would prove nothing"
for a in "${ORBSDK_PORTLIBS}"/lib/*.a; do
  both="$(comm -12 <(printf '%s\n' "${c11}") <(defined "${a}") | tr '\n' ' ')"
  [[ -z ${both} ]] || die "$(basename "${a}") defines C11 thread functions: ${both}"
done
printf 'ok       no portlib defines a C11 thread function\n'

# 2. A prefix holding one stamp: the configure passes with this sysroot's ABI and fails with another.
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
mkdir -p "${W}/prefix/share/orbsdk/portlibs" "${W}/src"
printf 'cmake_minimum_required(VERSION 3.16)\nproject(stamp_probe C)\n' > "${W}/src/CMakeLists.txt"
probe() { rm -rf "${W}/b"; cmake -G Ninja -S "${W}/src" -B "${W}/b" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" -DORBSDK_PORTLIBS="${W}/prefix" >"${W}/log" 2>&1; }
stamp() { printf '%s\ntarget: %s\n' "$1" "${ORBSDK_TARGET}" > "${W}/prefix/share/orbsdk/portlibs/probe.abi"; }
stamp "$(head -1 "${ORBSDK_SYSROOT}/.orbsdk-abi")"
probe || { tail -5 "${W}/log" >&2; die "a portlib with this sysroot's ABI stops the configure"; }
stamp 0000000000000000
if probe; then die "a portlib stamped with another ABI does not stop the configure"; fi
grep -q 'portlibs built on another sysroot ABI' "${W}/log" || die "the configure failed, but not on the stamp: $(grep -m1 'CMake Error' "${W}/log")"
printf 'ok       a stale stamp stops the configure, and a current one does not\n'

# 3. The shadow check, with a planted collision as the negative control. Section 1 is the positive
# half — the real prefix shares no path with the sysroot — and on its own it proves nothing, because a
# check that never fires looks the same as one that cannot. So: a scratch prefix holding two files the
# sysroot certainly also has, one a header by path and one an archive by its -l name. Both must be
# named. ORB-74, decision-26.
mkdir -p "${W}/shadow/include" "${W}/shadow/lib"
: > "${W}/shadow/include/stdio.h"
: > "${W}/shadow/lib/libc.a"
[[ -e ${ORBSDK_SYSROOT}/usr/include/stdio.h && -e ${ORBSDK_SYSROOT}/usr/lib/libc.a ]] \
  || die "the control needs usr/include/stdio.h and usr/lib/libc.a in the sysroot"
ORBSDK_PORTLIBS="${W}/shadow" "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check --all >"${W}/shadow.log" 2>&1 || true
grep -q 'the sysroot answers include/stdio.h first' "${W}/shadow.log" \
  || die "a header the sysroot also has was not reported: $(tail -3 "${W}/shadow.log" | tr '\n' ' ')"
grep -q -- '-lc resolves in the sysroot too' "${W}/shadow.log" \
  || die "an archive whose -l name the sysroot also answers was not reported"
printf 'ok       a path the sysroot also answers fails the check, and the real prefix has none\n'

# 4. FreeType is consumable, both routes, and the sysroot answers for none of it. ORB-89, decision-28.
#
# ⚠ SECTIONS 1-3 WOULD ALL PASS ON A PORTLIB NOTHING CAN LINK. They check the prefix against the
# recipe and against the sysroot; none of them compiles anything. FreeType is the case that showed why
# that is not enough: find_package(freetype CONFIG REQUIRED) configures cleanly and then fails at
# generate time, because upstream's exported config names ZLIB::ZLIB without a find_dependency(ZLIB)
# to define it. A consumer has to find zlib first, and only a build says so.
mkdir -p "${W}/ft"
cat > "${W}/ft/main.c" <<'EOF'
#include <ft2build.h>
#include FT_FREETYPE_H
int main(void) {
  FT_Library lib;
  if (FT_Init_FreeType(&lib)) return 1;
  return FT_Done_FreeType(lib);
}
EOF
# The CMake route. ZLIB first, for the reason above; ports/libraries/freetype.recipe states it too.
cat > "${W}/ft/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.16)
project(ft_probe C)
find_package(ZLIB CONFIG REQUIRED)
find_package(freetype CONFIG REQUIRED)
add_executable(ft_probe main.c)
target_link_libraries(ft_probe PRIVATE freetype)
EOF
cmake -G Ninja -S "${W}/ft" -B "${W}/ft/b" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" >"${W}/ft.log" 2>&1 \
  && cmake --build "${W}/ft/b" >>"${W}/ft.log" 2>&1 \
  || { tail -6 "${W}/ft.log" >&2; die "find_package(freetype) does not build a program"; }
# The pkg-config route, which is what a configure script uses; freetype2.pc's Requires pulls zlib in.
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${W}/ft/main.c" $("${ORBSDK_BIN}/${ORBSDK_TARGET}-pkg-config" --cflags --libs freetype2) \
  -o "${W}/ft/pc-probe" >>"${W}/ft.log" 2>&1 || { tail -6 "${W}/ft.log" >&2; die "pkg-config freetype2 does not build a program"; }
# Both must be complete: an unresolved inflate means zlib did not come along.
for p in "${W}/ft/b/ft_probe" "${W}/ft/pc-probe"; do
  [[ -s ${p} ]] || die "$(basename "${p}") was not produced"
  ! "${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${p}" | grep inflate >/dev/null \
    || die "$(basename "${p}") leaves inflate undefined; zlib did not travel with freetype"
done
# ⚠ And the sysroot must hold none of it: the headers were in usr/include/freetype and ft2build.h, and
# the import stub libfreetype.so would have taken -lfreetype from the portlib's archive. The shadow
# check in section 3 could not have caught the header half, because FreeType installs under
# include/freetype2/ and that is a different path from the sysroot's.
for stale in usr/include/ft2build.h usr/include/freetype usr/lib/libfreetype.so; do
  [[ ! -e ${ORBSDK_SYSROOT}/${stale} ]] || die "${stale} is back in the sysroot; FreeType is a portlib (decision-28)"
done
printf 'ok       freetype builds through find_package and through pkg-config, and the sysroot has none of it\n'

# 4b. libGL has every command that Mesa's headers declare, and a program with OpenGL 2.1 links on both routes. doc-44.
want="$(cat "${ORBSDK_PORTLIBS}"/include/GL/{gl,glext}.h | tr '\n' ' ' | grep -oE 'APIENTRY +gl[A-Z][A-Za-z0-9_]+ *\(' | grep -oE 'gl[A-Z][A-Za-z0-9_]+' | sort -u)"
missing="$(comm -23 <(printf '%s\n' "${want}") <(defined "${ORBSDK_PORTLIBS}/lib/libGL.a"))"
[[ -n ${want} && -z ${missing} ]] || die "OpenGL commands without a function: ${missing//$'\n'/ }"
GLX=(-G Ninja -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" -DORBSDK_TARGET="${ORBSDK_TARGET}")
cmake -S "${ORBSDK_ROOT}/examples/opengl" -B "${W}/gl" "${GLX[@]}" >"${W}/gl.log" 2>&1 && cmake --build "${W}/gl" >>"${W}/gl.log" 2>&1 \
  || { tail -6 "${W}/gl.log" >&2; die "examples/opengl does not build with find_package(OpenGL)"; }
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${ORBSDK_ROOT}/examples/opengl/main.c" \
  $("${ORBSDK_BIN}/${ORBSDK_TARGET}-pkg-config" --cflags --libs sdl2 gl) -lc++ -lm -o "${W}/gl-pc" >"${W}/gl.log" 2>&1 \
  || { tail -6 "${W}/gl.log" >&2; die "pkg-config sdl2 gl does not build a program"; }
printf 'ok       libGL has %s commands, and a program links them through find_package and through pkg-config\n' "$(wc -l <<<"${want}" | tr -d ' ')"

# 4c. SDL2_mixer is consumable on both routes, and it has the formats that doc-48 lists.
mkdir -p "${W}/mix"
cat > "${W}/mix/main.c" <<'EOF'
#include <SDL.h>
#include <SDL_mixer.h>
int main(int argc, char **argv) {
  (void)argc; (void)argv;
  return Mix_Init(MIX_INIT_MP3 | MIX_INIT_OGG | MIX_INIT_FLAC | MIX_INIT_MID) == 0 || Mix_OpenAudio(48000, AUDIO_S16SYS, 2, 1024) != 0;
}
EOF
cat > "${W}/mix/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.16)
project(mix_probe C CXX)
find_package(SDL2 CONFIG REQUIRED)
find_package(SDL2_mixer CONFIG REQUIRED)
add_executable(mix_probe main.c)
target_link_libraries(mix_probe PRIVATE SDL2_mixer::SDL2_mixer-static SDL2::SDL2-static)
EOF
cmake -S "${W}/mix" -B "${W}/mix/b" "${GLX[@]}" >"${W}/mix.log" 2>&1 && cmake --build "${W}/mix/b" >>"${W}/mix.log" 2>&1 \
  || { tail -6 "${W}/mix.log" >&2; die "find_package(SDL2_mixer) does not build a program"; }
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" "${W}/mix/main.c" \
  $("${ORBSDK_BIN}/${ORBSDK_TARGET}-pkg-config" --cflags --libs SDL2_mixer) -lc++ -lm -o "${W}/mix/pc-probe" >"${W}/mix.log" 2>&1 \
  || { tail -6 "${W}/mix.log" >&2; die "pkg-config SDL2_mixer does not build a program"; }
mixer="$(defined "${ORBSDK_PORTLIBS}/lib/libSDL2_mixer.a")"
for i in WAV OGG MINIMP3 DRFLAC TIMIDITY; do
  grep -qx "Mix_MusicInterface_${i}" <<<"${mixer}" || die "SDL2_mixer has no ${i}"
done
printf 'ok       SDL2_mixer has WAV, OGG, MP3, FLAC and MIDI, and a program links it on both routes\n'

# 4d. A program's own prefix (ORBSDK_EXTRA_PREFIXES) is found on both routes, and WHOLE_ARCHIVE links an object that
# nothing names.
X="${W}/own/prefix"; mkdir -p "${X}/lib/pkgconfig" "${X}/include"
printf 'int own(void);\n' > "${X}/include/own.h"
printf 'int own(void) { return 0; }\n' > "${W}/own/own.c"
printf '__attribute__((constructor)) void own_unnamed(void) {}\n' > "${W}/own/unnamed.c"
for f in own unnamed; do "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" -c "${W}/own/${f}.c" -o "${W}/own/${f}.o" || die "own ${f}.c"; done
"${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${X}/lib/libown.a" "${W}/own/own.o" "${W}/own/unnamed.o"
printf 'prefix=${pcfiledir}/../..\nName: own\nDescription: a test\nVersion: 1.2\nLibs: -L${prefix}/lib -lown\nCflags: -I${prefix}/include\n' \
  > "${X}/lib/pkgconfig/own.pc"
printf '#include <own.h>\nint main(void) { return own(); }\n' > "${W}/own/main.c"
cat > "${W}/own/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.24)
project(own_probe C)
find_package(PkgConfig REQUIRED)
pkg_check_modules(OWN REQUIRED own=1.2)
find_library(OWN_LIBRARY own REQUIRED)
find_path(OWN_INCLUDE own.h REQUIRED)
add_executable(own_probe main.c)
target_include_directories(own_probe PRIVATE ${OWN_INCLUDE})
target_link_libraries(own_probe PRIVATE "$<LINK_LIBRARY:WHOLE_ARCHIVE,${OWN_LIBRARY}>")
EOF
own=(-G Ninja -S "${W}/own" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake")
if cmake "${own[@]}" -B "${W}/own/without" >"${W}/own.log" 2>&1; then die "the library of a program's own prefix is found without the prefix"; fi
{ cmake "${own[@]}" -B "${W}/own/b" -DORBSDK_EXTRA_PREFIXES="${X}" && cmake --build "${W}/own/b"; } >"${W}/own.log" 2>&1 \
  || { tail -6 "${W}/own.log" >&2; die "a program's own prefix is not found"; }
"${ORBSDK_LLVM_BIN}/llvm-nm" "$(find "${W}/own/b" -maxdepth 1 -name 'own_probe*' -type f | head -1)" | grep own_unnamed >/dev/null \
  || die "WHOLE_ARCHIVE left out an object"
printf 'ok       a program finds the libraries of its own prefix, and links a whole archive\n'

# 5. What the stamp is a hash OF. decision-17, ORB-90.
#
# ⚠ SECTION 2 CHECKS THAT A STALE STAMP STOPS A BUILD; it says nothing about whether the stamp changes
# when the sysroot does. Those are different questions, and the second one had a wrong answer for
# months: the stamp hashed usr/include only, so removing an import stub — which decides what a `-l`
# name resolves to — left it unchanged. ORB-89 hit exactly that, 509 libraries to 508 with the stamp
# standing still.
STAMP="${ORBSDK_ROOT}/scripts/abi-stamp.py"
[[ -f ${STAMP} ]] || die "no scripts/abi-stamp.py"
# The real sysroot first: the build must have recorded what the tool computes, or the two have drifted.
real="$(python3 "${STAMP}" "${ORBSDK_SYSROOT}")" || die "abi-stamp.py failed on the real sysroot"
[[ ${real} == "$(cat "${ORBSDK_SYSROOT}/.orbsdk-abi")" ]] \
  || die "the sysroot records $(cat "${ORBSDK_SYSROOT}/.orbsdk-abi") and abi-stamp.py computes ${real}"

# Then a synthetic sysroot, because each case has to be produced on purpose and the real one is 63 MB.
S="${W}/stamp"
mkdir -p "${S}/usr/include/sys" "${S}/usr/lib"
printf 'int f(void);\n' > "${S}/usr/include/a.h"
printf '#define X 1\n'   > "${S}/usr/include/sys/b.h"
: > "${S}/usr/lib/libfoo.a"
st() { python3 "${STAMP}" "${S}"; }
base="$(st)"
[[ -n ${base} ]] || die "abi-stamp.py produced nothing for the synthetic sysroot"

# die() exits, so reaching the end of this section is the pass.
moves() { # moves <what> <command...>
  local what="$1" now; shift
  "$@" || die "${what}: the change itself failed"
  now="$(st)"
  [[ ${now} != "${base}" ]] || die "${what} did not move the stamp (${base})"
}
holds() { # holds <what> <command...>
  local what="$1" now; shift
  "$@" || die "${what}: the change itself failed"
  now="$(st)"
  [[ ${now} == "${base}" ]] || die "${what} moved the stamp (${base} -> ${now}) and must not"
}

# An import stub appearing is the ORB-90 case, and its removal must return the stamp to where it was —
# otherwise the hash depends on history rather than on the tree.
moves "an added import stub (usr/lib/libbar.so)" touch "${S}/usr/lib/libbar.so"
holds "removing that stub again" rm "${S}/usr/lib/libbar.so"
moves "an added archive (usr/lib/libbaz.a)" touch "${S}/usr/lib/libbaz.a"
holds "removing that archive again" rm "${S}/usr/lib/libbaz.a"
# Content, not just names: a stub that gains a symbol keeps its filename.
moves "a changed library's content" bash -c "printf x > '${S}/usr/lib/libfoo.a'"
holds "putting that content back" bash -c ": > '${S}/usr/lib/libfoo.a'"
moves "a changed header" bash -c "printf 'int g(void);\n' >> '${S}/usr/include/a.h'"
holds "putting the header back" bash -c "printf 'int f(void);\n' > '${S}/usr/include/a.h'"
# ⚠ The tree's name is in the hash, so the same bytes at the same relative path in the OTHER tree is a
# different sysroot. Without this a header moving into usr/lib would be invisible.
moves "the same file moved from usr/include to usr/lib" bash -c "mv '${S}/usr/include/a.h' '${S}/usr/lib/a.h'"
holds "moving it back" bash -c "mv '${S}/usr/lib/a.h' '${S}/usr/include/a.h'"
printf 'ok       the stamp covers both trees, by path and content\n'

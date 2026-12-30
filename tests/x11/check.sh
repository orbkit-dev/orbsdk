#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# A program with Linux's window code builds for the console of ORBSDK_TARGET: X11 and Xcursor link, and Vulkan's three
# functions that runtime/x11 answers go to it. That it works is for a console to show (doc-39).
#
#   tests/x11/check.sh        0 ok · 1 failed · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -f ${ORBSDK_PORTLIBS}/lib/libSDL2.a && -d ${ORBSDK_PORTLIBS}/include/vulkan ]] || incomplete "no SDL2 or Mesa; run tools/orbis-portlib.sh build --all"
"${ORBSDK_ROOT}/scripts/fetch-x11.sh" >/dev/null || incomplete "no X11 headers"

W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
mkdir "${W}/src"; cp "${ORBSDK_ROOT}/tests/x11/window.c" "${W}/src/"
cat > "${W}/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.16)
project(x11 C CXX)
set(SDL2_ORBIS_NO_GL_STACK ON)
find_package(SDL2 CONFIG REQUIRED)
add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
add_subdirectory("${ORBSDK_ROOT}/runtime/x11" orbsdk-x11)
target_compile_options(X11 PRIVATE -Wall -Wextra -Werror)
add_library(engine STATIC window.c)
target_link_libraries(engine PRIVATE X11 Xcursor)   # as an engine does
file(WRITE "${CMAKE_BINARY_DIR}/main.cpp" "extern \"C\" int window(void); int main() { return window(); }\n")
add_executable(program "${CMAKE_BINARY_DIR}/main.cpp")
target_link_libraries(program PRIVATE engine)
CMAKE
cmake -G Ninja -S "${W}/src" -B "${W}/b" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release > "${W}/log" 2>&1 \
  && cmake --build "${W}/b" >> "${W}/log" 2>&1 || { grep -E "error|undefined" "${W}/log" | head -5 >&2; tail -3 "${W}/log" >&2; die "the program does not build"; }
symbols="$("${ORBSDK_LLVM_BIN}/llvm-nm" "${W}/b/program")"
for f in vkCreateInstance vkGetInstanceProcAddr vkEnumerateInstanceExtensionProperties; do
  grep -q " T __wrap_${f}$" <<<"${symbols}" || die "${f} does not go through X11"
done
printf 'ok       a program with X11 windows and VK_KHR_xlib_surface builds for %s\n' "${ORBSDK_TARGET}"

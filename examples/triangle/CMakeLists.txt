# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# A triangle through RADV: ps4-vkloader, Mesa's driver and a swapchain on video-out.
#
#   cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake \
#         [-DORBIS_MESA_SRC=<mesa checkout>] [-DORBIS_MESA_BUILD=<tests/mesa build>]
cmake_minimum_required(VERSION 3.16)
project(orbsdk_triangle C)
if(NOT PS4 OR NOT ORBSDK_ROOT)
  message(FATAL_ERROR "configure with -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake")
endif()

# The console loads no shader files; the SPIR-V is compiled into a header.
find_program(GLSLANG NAMES glslangValidator glslang REQUIRED)
function(orbis_spv stem)
  add_custom_command(
    OUTPUT  "${CMAKE_CURRENT_BINARY_DIR}/tri_${stem}_spv.h"
    COMMAND "${GLSLANG}" -V "${CMAKE_CURRENT_LIST_DIR}/tri.${stem}"
            --vn "tri_${stem}_spv" -o "${CMAKE_CURRENT_BINARY_DIR}/tri_${stem}_spv.h"
    DEPENDS "${CMAKE_CURRENT_LIST_DIR}/tri.${stem}"
    COMMENT "glslang: tri.${stem} -> tri_${stem}_spv.h")
endfunction()
orbis_spv(vert)
orbis_spv(frag)

add_executable(triangle
  triangle.c
  "${CMAKE_CURRENT_BINARY_DIR}/tri_vert_spv.h"
  "${CMAKE_CURRENT_BINARY_DIR}/tri_frag_spv.h")
target_include_directories(triangle PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
target_link_libraries(triangle PRIVATE ps4-vkloader)

orbsdk_verify()
ps4_create_eboot(triangle)
ps4_create_pkg(triangle TITLE_ID ORBS00009 TITLE "orbsdk triangle")

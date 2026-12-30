# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# A triangle through RADV: ps4-vkloader, Mesa's driver and a swapchain on video-out.
#
#   cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake
#   ORBSDK_TARGET=prospero in the environment builds it for the PlayStation 5.
#
# Mesa comes from the portlibs prefix: tools/orbis-portlib.sh build orbis-mesa.
cmake_minimum_required(VERSION 3.16)
project(orbsdk_triangle C)
if(NOT ORBSDK_ROOT)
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
orbis_create_eboot(triangle)
# A PlayStation 5 title is a folder, not a package; its eboot.bin is this one. See doc-29.
if(PS4)
  orbis_create_pkg(triangle TITLE_ID ORBS00009 TITLE "orbsdk triangle")
endif()

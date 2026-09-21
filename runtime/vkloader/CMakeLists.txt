# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# ps4-vkloader: the vk* entry points a program calls, forwarded to the RADV ICD linked into it. The
# console has no Vulkan loader. See doc-12.
#
#   add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
#   target_link_libraries(<app> PRIVATE ps4-vkloader)
cmake_minimum_required(VERSION 3.16)

set(ORBIS_MESA_BUILD "$ENV{HOME}/.cache/orbsdk-mesa/build"
    CACHE PATH "Mesa's cross build directory (tests/mesa/build.sh)")
set(ORBIS_MESA_SRC "${ORBSDK_ROOT}/../mesa-ps4"
    CACHE PATH "the Mesa checkout, for the Vulkan headers the driver was built against")

set(RADV_ARCHIVE "${ORBIS_MESA_BUILD}/src/amd/vulkan/libvulkan_radeon.a")
if(NOT EXISTS "${RADV_ARCHIVE}")
  message(FATAL_ERROR "ps4-vkloader: no RADV archive at ${RADV_ARCHIVE}; run tests/mesa/build.sh or set ORBIS_MESA_BUILD")
endif()
if(NOT EXISTS "${ORBIS_MESA_SRC}/include/vulkan/vulkan.h")
  message(FATAL_ERROR "ps4-vkloader: no Vulkan headers at ${ORBIS_MESA_SRC}/include; set ORBIS_MESA_SRC")
endif()
# RADV's shader cache calls deflate, inflate and crc32; Mesa builds zlib as a meson subproject.
file(GLOB ORBIS_ZLIB_ARCHIVE "${ORBIS_MESA_BUILD}/subprojects/zlib-*/libz.a")
if(NOT ORBIS_ZLIB_ARCHIVE)
  message(FATAL_ERROR "ps4-vkloader: no libz.a under ${ORBIS_MESA_BUILD}/subprojects/zlib-*/")
endif()

add_library(ps4-vkloader STATIC
  ${CMAKE_CURRENT_LIST_DIR}/vkloader.c
  ${CMAKE_CURRENT_LIST_DIR}/vkthunks.c)
# PUBLIC: the program must compile against the vulkan_core.h the driver was built with.
target_include_directories(ps4-vkloader PUBLIC "${CMAKE_CURRENT_LIST_DIR}" "${ORBIS_MESA_SRC}/include")
# The whole driver is linked, and its stubs with it; INTERFACE so they reach the executable's link.
target_link_libraries(ps4-vkloader INTERFACE
  -Wl,--whole-archive "${RADV_ARCHIVE}" -Wl,--no-whole-archive
  "${ORBIS_ZLIB_ARCHIVE}"
  -lSceGnmDriver
  -lSceVideoOut)

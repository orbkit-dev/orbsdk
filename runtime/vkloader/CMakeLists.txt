# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# ps4-vkloader: the vk* entry points a program calls, forwarded to the RADV ICD linked into it. The
# console has no Vulkan loader. See doc-12.
#
#   add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
#   target_link_libraries(<app> PRIVATE ps4-vkloader)
cmake_minimum_required(VERSION 3.16)

# RADV, its zlib and the Vulkan headers it was built with, from the portlibs prefix (decision-17).
find_package(OrbisMesa CONFIG REQUIRED)
if(NOT OrbisMesa_ZLIB_LIBRARY)
  message(FATAL_ERROR "ps4-vkloader: OrbisMesa has no zlib; RADV's shader cache calls deflate, inflate and crc32")
endif()

add_library(ps4-vkloader STATIC
  ${CMAKE_CURRENT_LIST_DIR}/vkloader.c
  ${CMAKE_CURRENT_LIST_DIR}/vkthunks.c)
# PUBLIC: the program must compile against the vulkan_core.h the driver was built with.
target_include_directories(ps4-vkloader PUBLIC "${CMAKE_CURRENT_LIST_DIR}" "${OrbisMesa_INCLUDE_DIR}")
if(PROSPERO)
  set(_vkloader_gpu -lSceAgc -lSceAgcDriver)
else()
  set(_vkloader_gpu -lSceGnmDriver)
endif()
# The whole driver is linked, and its stubs with it; INTERFACE so they reach the executable's link.
target_link_libraries(ps4-vkloader INTERFACE
  -Wl,--whole-archive "${OrbisMesa_RADV_LIBRARY}" -Wl,--no-whole-archive
  "${OrbisMesa_ZLIB_LIBRARY}"
  ${_vkloader_gpu}
  -lSceVideoOut)

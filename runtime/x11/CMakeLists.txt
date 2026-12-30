# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# X11 and Xcursor, for a program whose window code is Linux's. See x11.c.
#
#   find_package(SDL2 CONFIG REQUIRED)
#   add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
#   add_subdirectory("${ORBSDK_ROOT}/runtime/x11" orbsdk-x11)
#
# The program then links X11 as it does on Linux. An engine that asks CMake for UNIX first has to be given the two
# libraries by hand. doc-39.
cmake_minimum_required(VERSION 3.16)

# In an installed SDK the headers are beside this file.
set(_x11_include "${CMAKE_CURRENT_LIST_DIR}/include")
if(NOT EXISTS "${_x11_include}")
  set(_x11_include "${ORBSDK_BUILD}/x11/include")
endif()
if(NOT EXISTS "${_x11_include}/X11/Xlib.h")
  message(FATAL_ERROR "orbsdk: no X11 headers at ${_x11_include}; run scripts/fetch-x11.sh")
endif()

add_library(X11 STATIC "${CMAKE_CURRENT_LIST_DIR}/x11.c")
target_include_directories(X11 PUBLIC "${_x11_include}")
target_link_libraries(X11 PUBLIC SDL2::SDL2 ps4-vkloader)
# As libraries, because CMake does not pass link options on through a static library's PRIVATE dependency.
target_link_libraries(X11 INTERFACE
  -Wl,--wrap=vkCreateInstance
  -Wl,--wrap=vkEnumerateInstanceExtensionProperties
  -Wl,--wrap=vkGetInstanceProcAddr)
add_library(Xcursor INTERFACE)
target_link_libraries(Xcursor INTERFACE X11)

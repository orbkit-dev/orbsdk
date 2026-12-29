# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# SDL2 on both consoles from one source.
#
#   cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake -DORBSDK_TARGET=orbis|prospero
#
# SDL2 comes from the portlibs prefix: ORBSDK_TARGET=<target> tools/orbis-portlib.sh build sdl2.
cmake_minimum_required(VERSION 3.16)
project(orbsdk_sdl2 C)
if(NOT ORBSDK_ROOT)
  message(FATAL_ERROR "configure with -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake")
endif()

find_package(SDL2 REQUIRED CONFIG)
add_executable(sdl2 main.c)
target_link_libraries(sdl2 PRIVATE SDL2::SDL2-static)

orbsdk_verify()
orbis_create_eboot(sdl2)
if(PS4)
  orbis_create_pkg(sdl2 TITLE_ID ORBS00032 TITLE "orbsdk SDL2")
endif()

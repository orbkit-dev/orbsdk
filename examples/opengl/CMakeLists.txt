# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# OpenGL 2.1 in an SDL2 window on both consoles, with the functions called by name from libGL.
#
#   cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake -DORBSDK_TARGET=orbis|prospero
#
# SDL2, libGL and Mesa come from the portlibs prefix: ORBSDK_TARGET=<target> tools/orbis-portlib.sh build --all.
cmake_minimum_required(VERSION 3.16)
project(orbsdk_opengl C)
if(NOT ORBSDK_ROOT)
  message(FATAL_ERROR "configure with -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake")
endif()

find_package(SDL2 REQUIRED CONFIG)
find_package(OpenGL REQUIRED)
add_executable(opengl main.c)
target_link_libraries(opengl PRIVATE SDL2::SDL2-static OpenGL::GL m)

orbsdk_verify()
orbis_create_app(opengl TITLE_ID ORBS00051 TITLE "orbsdk OpenGL")

# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The smallest program: an eboot.bin, and on the PlayStation 4 a package.
#
#   cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake && cmake --build build
cmake_minimum_required(VERSION 3.16)
project(orbsdk_hello C)

add_executable(hello hello.c)
orbsdk_verify()
orbis_create_eboot(hello)
if(ORBSDK_TARGET STREQUAL "orbis")
  orbis_create_pkg(hello TITLE_ID ORBS00008 TITLE "orbsdk hello")
endif()

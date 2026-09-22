# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The smallest program on orbsdk: the sysroot's headers, the link, ps4-app's log and a package.
#
#   cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake && cmake --build build
cmake_minimum_required(VERSION 3.16)
# The toolchain file is read by project(), so PS4 can only be checked after it.
project(orbsdk_hello C)
if(NOT PS4 OR NOT ORBSDK_ROOT)
  message(FATAL_ERROR "configure with -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake")
endif()

add_executable(hello hello.c)
# ps4-app is the log sink orbis_log() writes to; without one registered, orbis_log() is silent.
add_subdirectory("${ORBSDK_ROOT}/runtime/ps4-app" ps4-app)
target_link_libraries(hello PRIVATE ps4-app)

orbsdk_verify()
orbis_create_eboot(hello)
orbis_create_pkg(hello TITLE_ID ORBS00008 TITLE "orbsdk hello")

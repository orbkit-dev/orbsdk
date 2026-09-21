# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# ps4-app: the log tee, the /app0/ps4-run.cfg reader and the termination policy. Opt-in, and built by
# the consumer so that the build stamp names the consumer's revision. ORB-40.
#
#   add_subdirectory("${ORBSDK_ROOT}/runtime/ps4-app" ps4-app)
#   target_link_libraries(<app> PRIVATE ps4-app)
cmake_minimum_required(VERSION 3.16)
project(orbsdk-ps4-app CXX)

if(NOT PS4)
  message(FATAL_ERROR "ps4-app builds only with cmake/orbsdk.cmake")
endif()

set(PS4_APP_STAMP_REPO "${CMAKE_SOURCE_DIR}" CACHE PATH
    "repository whose revision goes into the build stamp; the consuming project by default")
# The date is fixed at the first configure, so an unchanged build keeps its bytes.
if(NOT DEFINED PS4_APP_BUILD_DATE_STICKY)
  execute_process(COMMAND date -u "+%Y-%m-%d %H:%M"
                  OUTPUT_VARIABLE _ps4_app_now OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
  set(PS4_APP_BUILD_DATE_STICKY "${_ps4_app_now}" CACHE INTERNAL "build-stamp date")
endif()
execute_process(COMMAND git -C "${PS4_APP_STAMP_REPO}" describe --always --dirty
                OUTPUT_VARIABLE _ps4_app_rev OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
if(NOT _ps4_app_rev)
  set(_ps4_app_rev "no-git")
endif()

add_library(ps4-app STATIC ps4_app.cpp)
target_compile_definitions(ps4-app PUBLIC
  PS4_APP_BUILD_STAMP="${PS4_APP_BUILD_DATE_STICKY} ${_ps4_app_rev}")

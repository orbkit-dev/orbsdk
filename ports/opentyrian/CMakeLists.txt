# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# OpenTyrian for the console of ORBSDK_TARGET. build.sh gives SOURCE, upstream's sources, and VERSION, their commit.
cmake_minimum_required(VERSION 3.16)
project(OpenTyrian C)
orbsdk_verify()
find_package(SDL2 CONFIG REQUIRED)

set(CMAKE_C_STANDARD 99)
file(GLOB SOURCES "${SOURCE}/src/*.c")
add_executable(opentyrian ${SOURCES} "${CMAKE_CURRENT_SOURCE_DIR}/launch.c")
target_compile_definitions(opentyrian PRIVATE NDEBUG TARGET_UNIX TYRIAN_DIR="/data/orbkit/opentyrian/data" OPENTYRIAN_VERSION="${VERSION}")
target_link_libraries(opentyrian PRIVATE SDL2::SDL2-static m)
target_link_options(opentyrian PRIVATE -Wl,--wrap=main)
orbis_create_app(opentyrian TITLE_ID "${TITLE_ID}" TITLE "${TITLE}" CONTENT_LABEL OPENTYRIAN
  ICON "${CMAKE_CURRENT_SOURCE_DIR}/icon0.png" VERSION "${APP_VERSION}" DATA "${LICENSES}")

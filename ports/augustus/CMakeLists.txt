# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Augustus, the Caesar III engine, for the console of ORBSDK_TARGET. Upstream's CMake file writes into its own sources, so
# the same source files are listed here. build.sh gives SOURCE, upstream's sources, ASSETS, the engine's own pictures, and
# VERSION.
cmake_minimum_required(VERSION 3.16)
project(augustus C CXX)
orbsdk_verify()
find_package(SDL2 CONFIG REQUIRED)
find_package(SDL2_mixer CONFIG REQUIRED)
find_package(ZLIB CONFIG REQUIRED)

set(CMAKE_C_STANDARD 99)
string(REPLACE "." ";" V "${VERSION}")
list(GET V 0 PROJECT_VERSION_MAJOR)
list(GET V 1 PROJECT_VERSION_MINOR)
list(GET V 2 PROJECT_VERSION_PATCH)
configure_file("${SOURCE}/gen/version.c.in" version.c)

file(GLOB_RECURSE GAME "${SOURCE}/src/*.c")
list(FILTER GAME EXCLUDE REGEX "/platform/(vita|switch|android|emscripten)/|/platform/crash_handler[.]c$")
file(GLOB PNG "${SOURCE}/ext/png/*.c")
list(FILTER PNG EXCLUDE REGEX "/(example|pngtest)[.]c$")
foreach(f xmlparse xmlrole xmltok)
  list(APPEND EXPAT "${SOURCE}/ext/expat/${f}.c")
endforeach()
add_executable(augustus ${GAME} ${PNG} ${EXPAT} "${CMAKE_CURRENT_BINARY_DIR}/version.c" "${CMAKE_CURRENT_SOURCE_DIR}/launch.c")
target_include_directories(augustus PRIVATE "${SOURCE}/src" "${SOURCE}/ext" "${SOURCE}/ext/png" "${SOURCE}/ext/expat")
target_compile_definitions(augustus PRIVATE TARGET_PLAYSTATION PLATFORM_USE_SOFTWARE_CURSOR XML_DEV_URANDOM
  CUSTOM_ASSETS_DIR="/app0")
target_link_libraries(augustus PRIVATE SDL2_mixer::SDL2_mixer-static SDL2::SDL2-static ZLIB::ZLIB m)
target_link_options(augustus PRIVATE -Wl,--wrap=main)
orbis_create_app(augustus TITLE_ID "${TITLE_ID}" TITLE "${TITLE}" CONTENT_LABEL AUGUSTUS
  ICON "${CMAKE_CURRENT_SOURCE_DIR}/icon0.png" DATA "${ASSETS}")

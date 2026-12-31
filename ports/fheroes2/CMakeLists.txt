# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The Heroes of Might and Magic II engine for the console of ORBSDK_TARGET. Upstream's CMake file writes into its own
# sources, so the same source files are listed here. build.sh gives SOURCE, upstream's sources, and DATA, the engine's
# own files.
cmake_minimum_required(VERSION 3.16)
project(fheroes2 C CXX)
orbsdk_verify()
find_package(SDL2 CONFIG REQUIRED)
find_package(SDL2_mixer CONFIG REQUIRED)
find_package(ZLIB CONFIG REQUIRED)

set(CMAKE_CXX_STANDARD 17)
file(GLOB ENGINE "${SOURCE}/src/engine/*.cpp")
file(GLOB_RECURSE GAME "${SOURCE}/src/fheroes2/*.cpp")
file(GLOB PARTS LIST_DIRECTORIES true "${SOURCE}/src/fheroes2/*")
list(FILTER PARTS EXCLUDE REGEX "[.]txt$")
add_executable(fheroes2 ${ENGINE} ${GAME} "${SOURCE}/src/thirdparty/libsmacker/smacker.c" "${CMAKE_CURRENT_SOURCE_DIR}/launch.c")
target_include_directories(fheroes2 PRIVATE "${SOURCE}/src/engine" "${SOURCE}/src/thirdparty/libsmacker" ${PARTS})
target_compile_definitions(fheroes2 PRIVATE TARGET_PLAYSTATION FHEROES2_DATA=/app0)
target_link_libraries(fheroes2 PRIVATE SDL2_mixer::SDL2_mixer-static SDL2::SDL2-static ZLIB::ZLIB m)
target_link_options(fheroes2 PRIVATE -Wl,--wrap=main)
orbis_create_app(fheroes2 TITLE_ID "${TITLE_ID}" TITLE "${TITLE}" CONTENT_LABEL FHEROES2
  ICON "${CMAKE_CURRENT_SOURCE_DIR}/icon0.png" DATA "${DATA}/files" "${DATA}/maps")

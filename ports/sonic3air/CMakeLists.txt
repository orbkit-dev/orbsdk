# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Sonic 3 A.I.R. for the console of ORBSDK_TARGET. Upstream's CMake file builds its own SDL and curl for a desktop, so
# the libraries are listed here, over the same source files. build.sh gives SOURCE, upstream's sources, DATA, the game's
# data from upstream's release, and CERTIFICATES, whom curl trusts.
cmake_minimum_required(VERSION 3.16)
project(Sonic3AIR C CXX)
orbsdk_verify()
find_package(SDL2 CONFIG REQUIRED)
find_package(OpenGL REQUIRED)
find_package(ZLIB REQUIRED)
set(CURL_USE_STATIC_LIBS ON)
find_package(CURL CONFIG REQUIRED)

set(CMAKE_CXX_STANDARD 17)
set(EXTERNAL "${SOURCE}/framework/external")
set(ENGINE "${SOURCE}/Oxygen/oxygenengine/source")
set(GAME "${SOURCE}/Oxygen/sonic3air/source")
set(MINIZIP "${EXTERNAL}/zlib/zlib/contrib/minizip")
set(VORBIS "${EXTERNAL}/ogg-vorbis")
add_compile_definitions(NO_DISCORD GLEW_STATIC GLEW_EGL GLEW_NO_GLU)
add_compile_options(-w "-ffile-prefix-map=${SOURCE}=sonic3air")
include_directories("${VORBIS}/libogg/include" "${VORBIS}/libvorbis/include" "${VORBIS}/libvorbis/lib" "${MINIZIP}"
  "${SOURCE}/librmx/source" "${SOURCE}/librmx/source/rmxmedia/_glew" "${SOURCE}/Oxygen/lemonscript/source"
  "${ENGINE}" "${GAME}" "${GAME}/external")

file(GLOB_RECURSE SOURCES
  "${SOURCE}/librmx/source/*.cpp" "${SOURCE}/librmx/source/rmxmedia/_glew/*.c" "${SOURCE}/Oxygen/lemonscript/source/lemon/*.cpp"
  "${ENGINE}/oxygen/*.cpp" "${ENGINE}/oxygen_netcore/*.cpp" "${GAME}/sonic3air/*.cpp")
file(GLOB LIBRARIES "${VORBIS}/libogg/src/*.c" "${VORBIS}/libvorbis/lib/*.c")
list(APPEND LIBRARIES "${MINIZIP}/ioapi.c" "${MINIZIP}/unzip.c" "${MINIZIP}/zip.c")
# FreeBSD's sys/socket.h does not bring the addresses with it, as Linux's does.
set_source_files_properties("${ENGINE}/oxygen_netcore/network/Sockets.cpp" PROPERTIES COMPILE_OPTIONS "-include;netinet/in.h")
add_executable(sonic3air ${SOURCES} ${LIBRARIES} "${CMAKE_CURRENT_SOURCE_DIR}/launch.c")
target_link_libraries(sonic3air PRIVATE SDL2::SDL2-static OpenGL::GL ZLIB::ZLIB CURL::libcurl m)
target_link_options(sonic3air PRIVATE -Wl,--wrap=main)

set(FILES "${CMAKE_CURRENT_SOURCE_DIR}/config.json:config.json" "${CERTIFICATES}:cacert.pem")
foreach(f enginedata.bin gamedata.bin audiodata.bin metadata.json scripts.bin)
  list(APPEND FILES "${DATA}/data/${f}:data/${f}")
endforeach()
orbis_create_app(sonic3air TITLE_ID "${TITLE_ID}" TITLE "${TITLE}" CONTENT_LABEL SONIC3AIR
  ICON "${CMAKE_CURRENT_SOURCE_DIR}/icon0.png" VERSION "${APP_VERSION}" DATA "${LICENSES}"
  EXTRA_FILES ${FILES})

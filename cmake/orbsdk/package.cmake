# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The CMake API for a program on orbsdk, included by cmake/Platform/{Orbis,Prospero}.cmake. ORB-41; see doc-12.
#
#   orbsdk_verify()                 in the project, after project(): the headers are the sysroot's
#   orbis_create_app(<target>       what the console installs, beside <target>: a .pkg for the PlayStation 4, the folder
#     TITLE_ID AAAA00000            <TITLE_ID>/ for the PlayStation 5
#     TITLE "..." [VERSION 01.00] [CONTENT_LABEL LABEL] [ICON icon0.png]
#     [DATA <directory>...]         each is /app0/<its name> in the program
#     [EXTRA_FILES <src>:<path in the program>...])
#   orbis_create_eboot(<target>)    only the eboot.bin (orbis-elf); orbis_create_app calls it
#
# The target deploy copies every app of the project to the console at ORBIS_CONSOLE; <target>-deploy copies one.
# -DORBIS_BUILD_PKG=OFF builds the eboot.bin alone.

if(DEFINED ORBSDK_PACKAGE_CMAKE_INCLUDED)
  return()
endif()
set(ORBSDK_PACKAGE_CMAKE_INCLUDED TRUE)

option(ORBIS_BUILD_PKG "Build what the console installs for every orbis_create_app target" ON)
set(ORBSDK_TOOLS "${ORBSDK_ROOT}/tools")

# Compiled with the project's own flags, so it fails if something put another include tree first.
function(orbsdk_verify)
  set(_src "
#include <pthread.h>
#include <signal.h>
#include <sys/param.h>
#include <sys/types.h>
#ifdef __cplusplus
#define ORBSDK_ASSERT static_assert
#else
#define ORBSDK_ASSERT _Static_assert
#endif
/* What differs between this sysroot and other headers that a project might put first. */
ORBSDK_ASSERT(sizeof(pthread_mutex_t) == sizeof(void *), \"the thread types are not FreeBSD's\");
ORBSDK_ASSERT(sizeof(mode_t) == 2, \"not the kernel's struct stat\");
ORBSDK_ASSERT(SIGUSR1 == 30, \"not the kernel's signal numbers\");
ORBSDK_ASSERT(PAGE_SIZE == 16384, \"not the console's page size\");
int main(void) { return 0; }
")
  get_property(_langs GLOBAL PROPERTY ENABLED_LANGUAGES)
  if("C" IN_LIST _langs)
    include(CheckCSourceCompiles)
    check_c_source_compiles("${_src}" ORBSDK_HEADERS_ARE_THE_SYSROOTS)
  else()
    include(CheckCXXSourceCompiles)
    check_cxx_source_compiles("${_src}" ORBSDK_HEADERS_ARE_THE_SYSROOTS)
  endif()
  if(NOT ORBSDK_HEADERS_ARE_THE_SYSROOTS)
    message(FATAL_ERROR "orbsdk: this project's headers are not the sysroot's; an -I or -isystem ahead of it replaces them")
  endif()
endfunction()

function(orbis_create_eboot target)
  get_target_property(_dir ${target} RUNTIME_OUTPUT_DIRECTORY)
  if(NOT _dir)
    set(_dir "${CMAKE_CURRENT_BINARY_DIR}")
  endif()
  get_property(_dirs GLOBAL PROPERTY ORBSDK_EBOOT_DIRECTORIES)
  if(_dir IN_LIST _dirs)
    message(FATAL_ERROR "orbis_create_eboot(${target}): ${_dir} already gets another program's eboot.bin; give this target its own RUNTIME_OUTPUT_DIRECTORY")
  endif()
  set_property(GLOBAL APPEND PROPERTY ORBSDK_EBOOT_DIRECTORIES "${_dir}")
  add_custom_command(TARGET ${target} POST_BUILD
    # orbis-elf takes each import's library and module from orbsdk's NID database (ORB-26, ORB-12).
    COMMAND "${ORBSDK_BIN}/${ORBSDK_TARGET}-elf" build $<TARGET_FILE:${target}>
            --oelf $<TARGET_FILE_DIR:${target}>/${target}.oelf
            --eboot $<TARGET_FILE_DIR:${target}>/eboot.bin
    COMMENT "${ORBSDK_TARGET}-elf: ${target} -> eboot.bin")
endfunction()

function(orbis_create_app target)
  cmake_parse_arguments(ARG "" "TITLE_ID;TITLE;VERSION;CONTENT_LABEL;ICON" "EXTRA_FILES;DATA" ${ARGN})
  if(ARG_UNPARSED_ARGUMENTS OR ARG_KEYWORDS_MISSING_VALUES)
    message(FATAL_ERROR "orbis_create_app(${target}): cannot use ${ARG_UNPARSED_ARGUMENTS} ${ARG_KEYWORDS_MISSING_VALUES}")
  endif()
  if(NOT ARG_TITLE_ID MATCHES "^[A-Z][A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9]$")
    message(FATAL_ERROR "orbis_create_app(${target}): TITLE_ID must be four capital letters and five digits, not '${ARG_TITLE_ID}'")
  endif()
  if(NOT ARG_TITLE)
    message(FATAL_ERROR "orbis_create_app(${target}): TITLE is required")
  endif()
  if(NOT ARG_VERSION)
    set(ARG_VERSION "01.00")
  elseif(NOT ARG_VERSION MATCHES "^[0-9][0-9][.][0-9][0-9]$")
    message(FATAL_ERROR "orbis_create_app(${target}): VERSION must look like 01.00, not '${ARG_VERSION}'")
  endif()
  if(NOT ARG_CONTENT_LABEL)
    set(ARG_CONTENT_LABEL "${ARG_TITLE_ID}")
  endif()
  string(LENGTH "${ARG_CONTENT_LABEL}" _len)
  if(_len GREATER 16)
    message(FATAL_ERROR "orbis_create_app(${target}): CONTENT_LABEL '${ARG_CONTENT_LABEL}' is longer than 16 characters")
  endif()

  orbis_create_eboot(${target})
  if(NOT ORBIS_BUILD_PKG)
    return()
  endif()

  # The title's own icon must already be a 512x512 PNG. Otherwise one is generated from TITLE_ID,
  # once, at configure time.
  if(ARG_ICON)
    get_filename_component(_icon "${ARG_ICON}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    if(NOT EXISTS "${_icon}")
      message(FATAL_ERROR "orbis_create_app(${target}): ICON ${_icon} does not exist")
    endif()
    # The package is a POST_BUILD step; a changed icon must relink.
    set_property(TARGET ${target} APPEND PROPERTY LINK_DEPENDS "${_icon}")
  else()
    find_program(ORBIS_PYTHON3 NAMES python3 REQUIRED)
    set(_icon "${CMAKE_CURRENT_BINARY_DIR}/pkg-assets/${target}-icon0.png")
    file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/pkg-assets")
    execute_process(COMMAND "${ORBIS_PYTHON3}" "${ORBSDK_TOOLS}/gen-icon0.py" --out "${_icon}" --title-id "${ARG_TITLE_ID}"
                    RESULT_VARIABLE _rc OUTPUT_QUIET)
    if(NOT _rc EQUAL 0)
      message(FATAL_ERROR "orbis_create_app(${target}): gen-icon0.py failed (${_rc})")
    endif()
  endif()

  # A directory keeps its name in the program: DATA assets is /app0/assets.
  set(_data_args "")
  foreach(_data IN LISTS ARG_DATA)
    get_filename_component(_data "${_data}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    if(NOT IS_DIRECTORY "${_data}")
      message(FATAL_ERROR "orbis_create_app(${target}): DATA ${_data} is not a directory")
    endif()
    # The directory, not its files: a long list does not fit into one command.
    list(APPEND _data_args --data "${_data}")
    file(GLOB_RECURSE _files CONFIGURE_DEPENDS "${_data}/*")
    set_property(TARGET ${target} APPEND PROPERTY LINK_DEPENDS ${_files})
  endforeach()

  set(_args ${_data_args}
    --eboot   "$<TARGET_FILE_DIR:${target}>/eboot.bin"
    --out-dir "$<TARGET_FILE_DIR:${target}>"
    --title-id "${ARG_TITLE_ID}"
    --title    "${ARG_TITLE}"
    --version  "${ARG_VERSION}"
    --content-label "${ARG_CONTENT_LABEL}"
    --icon     "${_icon}")
  foreach(_extra IN LISTS ARG_EXTRA_FILES)
    list(APPEND _args --extra "${_extra}")
    string(REGEX REPLACE ":.*" "" _extra "${_extra}")
    set_property(TARGET ${target} APPEND PROPERTY LINK_DEPENDS "${_extra}")
  endforeach()
  add_custom_command(TARGET ${target} POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E env "ORBSDK_TARGET=${ORBSDK_TARGET}" "${ORBSDK_TOOLS}/make-pkg.sh" ${_args}
    VERBATIM
    COMMENT "${ORBSDK_TARGET} app: ${target} -> ${ARG_TITLE_ID}")

  if(ORBSDK_TARGET STREQUAL "orbis")
    set(_what --pkg "$<TARGET_FILE_DIR:${target}>/${ARG_TITLE_ID}.pkg" --name "${target}-${ARG_TITLE_ID}")
  else()
    set(_what --app "$<TARGET_FILE_DIR:${target}>/${ARG_TITLE_ID}")
  endif()
  if(NOT TARGET deploy)
    add_custom_target(deploy)
  endif()
  add_custom_target(${target}-deploy COMMAND "${ORBSDK_TOOLS}/deploy.sh" ${_what} DEPENDS ${target} USES_TERMINAL VERBATIM)
  add_dependencies(deploy ${target}-deploy)
endfunction()

# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Apply a series from ports/patches to a source tree at configure time. doc-14.
#
#   include(${ORBSDK_ROOT}/cmake/orbsdk/patch.cmake)
#   orbis_patch_source(<family>/<project> <srcdir>)       idempotent: an applied patch is skipped
#   FetchContent_Declare(x ... PATCH_COMMAND ${ORBIS_PATCH_COMMAND} <family>/<project>)

if(DEFINED ORBIS_PATCH_INCLUDED)
  return()
endif()
set(ORBIS_PATCH_INCLUDED TRUE)

if(NOT ORBSDK_ROOT)
  get_filename_component(ORBSDK_ROOT "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
endif()
set(ORBIS_PATCH_REGISTRY "${ORBSDK_ROOT}/ports/patches" CACHE PATH "orbsdk's patch series")
set(ORBIS_PATCH_COMMAND "${CMAKE_COMMAND}" -DORBSDK_ROOT=${ORBSDK_ROOT}
    -P "${CMAKE_CURRENT_LIST_DIR}/patch-step.cmake" --
    CACHE STRING "Prefix for a FetchContent PATCH_COMMAND; append <family>/<project> <srcdir>")

function(orbis_patch_series out_var series_file)
  set(_names "")
  if(NOT EXISTS "${series_file}")
    message(FATAL_ERROR "orbis_patch: no SERIES at ${series_file}")
  endif()
  file(STRINGS "${series_file}" _lines)
  foreach(_l IN LISTS _lines)
    string(REGEX REPLACE "[ \t]*#.*$" "" _l "${_l}")
    if(_l MATCHES "^patch:[ \t]*(.+)$")
      string(STRIP "${CMAKE_MATCH_1}" _n)
      list(APPEND _names "${_n}")
    endif()
  endforeach()
  set(${out_var} "${_names}" PARENT_SCOPE)
endfunction()

function(orbis_patch_source project srcdir)
  set(_dir "${ORBIS_PATCH_REGISTRY}/${project}")
  if(NOT IS_DIRECTORY "${_dir}")
    message(FATAL_ERROR "orbis_patch: no series ${project} under ${ORBIS_PATCH_REGISTRY}")
  endif()
  find_package(Git REQUIRED)
  orbis_patch_series(_patches "${_dir}/SERIES")
  set(_applied 0)
  foreach(_p IN LISTS _patches)
    if(NOT EXISTS "${_dir}/${_p}")
      message(FATAL_ERROR "orbis_patch: ${project}'s SERIES names ${_p} and it is not there")
    endif()
    execute_process(COMMAND "${GIT_EXECUTABLE}" apply --reverse --check "${_dir}/${_p}"
                    WORKING_DIRECTORY "${srcdir}" RESULT_VARIABLE _rev
                    OUTPUT_QUIET ERROR_QUIET)
    if(_rev EQUAL 0)
      message(STATUS "orbis_patch: ${project}/${_p} already applied")
      continue()
    endif()
    execute_process(COMMAND "${GIT_EXECUTABLE}" apply --whitespace=nowarn "${_dir}/${_p}"
                    WORKING_DIRECTORY "${srcdir}" RESULT_VARIABLE _rc
                    ERROR_VARIABLE _err)
    if(NOT _rc EQUAL 0)
      message(FATAL_ERROR "orbis_patch: ${project}/${_p} would not apply to ${srcdir}\n${_err}")
    endif()
    math(EXPR _applied "${_applied}+1")
  endforeach()
  message(STATUS "orbis_patch: ${project} - ${_applied} patch(es) applied in ${srcdir}")
endfunction()

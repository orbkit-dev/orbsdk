# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# CMake toolchain file for the PlayStation 4 and the PlayStation 5:
#
#   cmake -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake ...
#
# The flags are in the compiler's config files (doc-16). A project gets the functions of cmake/orbsdk/package.cmake.

# The console (decision-29): -DORBSDK_TARGET, then the environment, then the PlayStation 4. Cached, so
# that a build directory keeps the target it was configured for whatever the environment says later.
if(NOT ORBSDK_TARGET)
  set(ORBSDK_TARGET "$ENV{ORBSDK_TARGET}")
  if(ORBSDK_TARGET STREQUAL "")
    set(ORBSDK_TARGET orbis)
  endif()
endif()
set(ORBSDK_TARGET "${ORBSDK_TARGET}" CACHE STRING "orbis (PlayStation 4) or prospero (PlayStation 5)")
if(ORBSDK_TARGET STREQUAL "orbis")
  set(CMAKE_SYSTEM_NAME    Orbis)
  set(PS4 TRUE)
  set(ORBIS TRUE)
elseif(ORBSDK_TARGET STREQUAL "prospero")
  set(CMAKE_SYSTEM_NAME    Prospero)
  set(PROSPERO TRUE)
else()
  message(FATAL_ERROR "orbsdk: ORBSDK_TARGET is '${ORBSDK_TARGET}'; use orbis or prospero")
endif()
set(CMAKE_SYSTEM_VERSION   1)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

# --- where things are: the same defaults as scripts/env.sh ----------------------------------------
if(NOT DEFINED ORBSDK_ROOT)
  # REALPATH: <root>/share/orbsdk/cmake is a link to this directory.
  get_filename_component(_orbsdk_here "${CMAKE_CURRENT_LIST_FILE}" REALPATH)
  get_filename_component(ORBSDK_ROOT "${_orbsdk_here}/../.." ABSOLUTE)
endif()
list(APPEND CMAKE_MODULE_PATH "${ORBSDK_ROOT}/cmake")
# An installed SDK (ORB-16, ORB-37): this file is <root>/share/orbsdk/cmake/orbsdk.cmake, and the
# root is the build directory. Nothing is read from the environment for it.
set(_orbsdk_build_default "${ORBSDK_ROOT}/build")
if(EXISTS "${ORBSDK_ROOT}/.orbsdk-installed")
  get_filename_component(_orbsdk_build_default "${ORBSDK_ROOT}/../.." ABSOLUTE)
  set(ORBSDK_BUILD "${_orbsdk_build_default}")
endif()
macro(_orbsdk_default var envvar default)
  if(NOT ${var})
    if(DEFINED ENV{${envvar}} AND NOT "$ENV{${envvar}}" STREQUAL "")
      set(${var} "$ENV{${envvar}}")
    else()
      set(${var} "${default}")
    endif()
  endif()
endmacro()
_orbsdk_default(ORBSDK_BUILD      ORBIS_BUILD       "${_orbsdk_build_default}")
# As scripts/env.sh: the other target's build directory is inside this one.
if(NOT ORBSDK_TARGET STREQUAL "orbis" AND NOT ORBSDK_BUILD MATCHES "/${ORBSDK_TARGET}$")
  set(ORBSDK_BUILD "${ORBSDK_BUILD}/${ORBSDK_TARGET}")
endif()
if(NOT ORBSDK_SYSROOT)
  set(ORBSDK_SYSROOT "${ORBSDK_BUILD}/sysroot")
endif()
_orbsdk_default(ORBSDK_PORTLIBS   ORBSDK_PORTLIBS   "${ORBSDK_BUILD}/portlibs")
# try_compile projects re-read this file without the outer -D values.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES
     ORBSDK_TARGET ORBSDK_ROOT ORBSDK_BUILD ORBSDK_SYSROOT ORBSDK_PORTLIBS ORBSDK_EXTRA_PREFIXES)

if(NOT EXISTS "${ORBSDK_SYSROOT}/.orbsdk-sysroot")
  message(FATAL_ERROR "orbsdk: no sysroot at ${ORBSDK_SYSROOT}; run scripts/build-sdk.sh")
endif()
set(CMAKE_SYSROOT "${ORBSDK_SYSROOT}")

# --- the compiler: orbis-clang and its config file --------------------------------------------------
set(ORBSDK_BIN "${ORBSDK_BUILD}/bin")
if(NOT EXISTS "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang")
  message(FATAL_ERROR "orbsdk: no ${ORBSDK_TARGET}-clang in ${ORBSDK_BIN}; run scripts/build-sdk.sh")
endif()
set(ORBSDK_LLVM_BIN "${ORBSDK_BIN}/llvm/bin")
# The program that writes a .pkg (scripts/build-pkgtool.sh).
set(ORBSDK_PKGTOOL "${ORBSDK_BUILD}/libexec/liborbispkg/PkgTool.Core")
# sonic3air's names for that directory, until its branch uses ORBSDK_PKGTOOL.
get_filename_component(ORBSDK_OPENORBIS_BIN "${ORBSDK_PKGTOOL}" DIRECTORY)
set(ORBSDK_OPENORBIS "${ORBSDK_OPENORBIS_BIN}")
set(CMAKE_C_COMPILER   "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang")
set(CMAKE_CXX_COMPILER "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang++")
set(CMAKE_ASM_COMPILER "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang")
set(CMAKE_AR           "${ORBSDK_LLVM_BIN}/llvm-ar")
set(CMAKE_RANLIB       "${ORBSDK_LLVM_BIN}/llvm-ranlib")
set(CMAKE_LINKER       "${ORBSDK_LLVM_BIN}/ld.lld")
set(CMAKE_STRIP        "${ORBSDK_LLVM_BIN}/llvm-strip")
set(PKG_CONFIG_EXECUTABLE "${ORBSDK_BIN}/${ORBSDK_TARGET}-pkg-config" CACHE FILEPATH "pkg-config for the portlibs")
# CMake keeps the compiler it detected first, so a build directory configured before orbis-clang,
# or with another SDK's orbis-clang, would go on compiling with that one.
file(GLOB _orbsdk_detected "${CMAKE_BINARY_DIR}/CMakeFiles/*/CMakeCCompiler.cmake")
foreach(_f IN LISTS _orbsdk_detected)
  file(STRINGS "${_f}" _cc REGEX "^set\\(CMAKE_C_COMPILER \"")
  if(_cc AND NOT _cc STREQUAL "set(CMAKE_C_COMPILER \"${CMAKE_C_COMPILER}\")")
    message(FATAL_ERROR "orbsdk: ${CMAKE_BINARY_DIR} was configured with another compiler (${_cc}); delete the build directory")
  endif()
endforeach()

file(STRINGS "${ORBSDK_SYSROOT}/.orbsdk-abi" ORBSDK_SYSROOT_ABI LIMIT_COUNT 1)

# --- there are no shared libraries on this platform -------------------------------------------------
# A program is one static image. A module (.prx) is a link with the driver's -shared, not a CMake library. doc-15.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_SHARED_LIBRARY_C_FLAGS   "")
set(CMAKE_SHARED_LIBRARY_CXX_FLAGS "")

# $<LINK_LIBRARY:WHOLE_ARCHIVE,...>, which CMake knows only for its own platforms.
set(CMAKE_CXX_LINK_LIBRARY_USING_WHOLE_ARCHIVE "-Wl,--whole-archive" "<LINK_ITEM>" "-Wl,--no-whole-archive")
set(CMAKE_CXX_LINK_LIBRARY_USING_WHOLE_ARCHIVE_SUPPORTED TRUE)
set(CMAKE_C_LINK_LIBRARY_USING_WHOLE_ARCHIVE "${CMAKE_CXX_LINK_LIBRARY_USING_WHOLE_ARCHIVE}")
set(CMAKE_C_LINK_LIBRARY_USING_WHOLE_ARCHIVE_SUPPORTED TRUE)

# --- finding things ---------------------------------------------------------------------------------
# The sysroot, then the portlibs prefix, which is also where `cmake --install` goes (decision-17).
set(CMAKE_FIND_ROOT_PATH "${ORBSDK_SYSROOT}" "${ORBSDK_PORTLIBS}")
list(APPEND CMAKE_PREFIX_PATH "${ORBSDK_PORTLIBS}")
# A program's own libraries: a list of prefixes, beside the portlibs.
set(ORBSDK_EXTRA_PREFIXES "" CACHE STRING "more prefixes with libraries for this program")
list(APPEND CMAKE_FIND_ROOT_PATH ${ORBSDK_EXTRA_PREFIXES})
list(APPEND CMAKE_PREFIX_PATH ${ORBSDK_EXTRA_PREFIXES})
set(CMAKE_INSTALL_PREFIX "${ORBSDK_PORTLIBS}" CACHE PATH "install prefix; orbsdk's portlibs prefix by default")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
# The portlibs' .pc files are relocatable (prefix=${pcfiledir}/../..), so no sysroot is prepended.
set(ENV{PKG_CONFIG_SYSROOT_DIR} "")
set(ENV{PKG_CONFIG_LIBDIR} "${ORBSDK_PORTLIBS}/lib/pkgconfig")
set(ENV{ORBSDK_EXTRA_PREFIXES} "${ORBSDK_EXTRA_PREFIXES}")   # for ${ORBSDK_TARGET}-pkg-config

# Every portlib must have been built on this sysroot's headers. tools/orbis-portlib.sh build passes
# ORBSDK_PORTLIBS_UNCHECKED while it rebuilds them.
if(NOT CMAKE_IN_TRY_COMPILE AND NOT ORBSDK_PORTLIBS_UNCHECKED AND "$ENV{ORBSDK_PORTLIBS_UNCHECKED}" STREQUAL "")
  file(GLOB _orbsdk_stamps "${ORBSDK_PORTLIBS}/share/orbsdk/portlibs/*.abi")
  set(_orbsdk_stale "")
  set(_orbsdk_foreign "")
  foreach(_s IN LISTS _orbsdk_stamps)
    file(STRINGS "${_s}" _abi LIMIT_COUNT 1)
    file(STRINGS "${_s}" _tgt REGEX "^target: ")
    string(REPLACE "target: " "" _tgt "${_tgt}")
    if(NOT _tgt STREQUAL ORBSDK_TARGET)
      get_filename_component(_n "${_s}" NAME_WE)
      list(APPEND _orbsdk_foreign "${_n} (${_tgt})")
    endif()
    if(NOT _abi STREQUAL ORBSDK_SYSROOT_ABI)
      get_filename_component(_n "${_s}" NAME_WE)
      list(APPEND _orbsdk_stale "${_n} (${_abi})")
    endif()
  endforeach()
  if(_orbsdk_foreign)
    string(JOIN ", " _orbsdk_foreign ${_orbsdk_foreign})
    message(FATAL_ERROR "orbsdk: portlibs built for another target than ${ORBSDK_TARGET}: ${_orbsdk_foreign}")
  endif()
  if(_orbsdk_stale)
    string(JOIN ", " _orbsdk_stale ${_orbsdk_stale})
    message(FATAL_ERROR "orbsdk: portlibs built on another sysroot ABI than ${ORBSDK_SYSROOT_ABI}: ${_orbsdk_stale}. "
                        "Rebuild them: ${ORBSDK_ROOT}/tools/orbis-portlib.sh build --all")
  endif()
endif()

# The API is also cmake/Platform/Orbis.cmake's; included here too for a project that calls
# orbsdk_verify() before project(), when no platform module has been read yet.
include("${CMAKE_CURRENT_LIST_DIR}/orbsdk/package.cmake")

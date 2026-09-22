# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# CMake toolchain file for the PlayStation 4 on orbsdk's assembled sysroot. ORB-11.
#
#   cmake -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake ...
#
# The compiler is <root>/bin/orbis-clang, whose config file carries every compile and link flag
# (ORB-13); this file sets no flag of its own. The sysroot comes from scripts/build-sysroot.sh. The
# system is Orbis: cmake/Platform/Orbis.cmake is Generic plus the API for programs (orbsdk_verify,
# orbis_create_eboot, orbis_create_pkg; cmake/orbsdk/package.cmake, doc-12).

set(CMAKE_SYSTEM_NAME      Orbis)
set(CMAKE_SYSTEM_VERSION   1)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(PS4 TRUE)
set(ORBIS TRUE)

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
_orbsdk_default(ORBSDK_SYSROOT    ORBSDK_SYSROOT    "${ORBSDK_BUILD}/sysroot")
_orbsdk_default(ORBSDK_PORTLIBS   ORBSDK_PORTLIBS   "${ORBSDK_BUILD}/portlibs")
# try_compile projects re-read this file without the outer -D values.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES
     ORBSDK_ROOT ORBSDK_SYSROOT ORBSDK_PORTLIBS)

if(NOT EXISTS "${ORBSDK_SYSROOT}/.orbsdk-sysroot")
  message(FATAL_ERROR "orbsdk: no sysroot at ${ORBSDK_SYSROOT}; run scripts/build-sysroot.sh")
endif()
set(CMAKE_SYSROOT "${ORBSDK_SYSROOT}")

# --- the compiler: orbis-clang and its config file --------------------------------------------------
set(ORBSDK_BIN "${ORBSDK_BUILD}/bin")
if(NOT EXISTS "${ORBSDK_BIN}/orbis-clang")
  message(FATAL_ERROR "orbsdk: no orbis-clang in ${ORBSDK_BIN}; run scripts/build-sysroot.sh")
endif()
set(ORBSDK_LLVM_BIN "${ORBSDK_BIN}/llvm/bin")
# OpenOrbis's packaging tools and the two modules a package ships: <root>/libexec/openorbis, a link to
# the SDK in a checkout's build and a copy in an installed root.
set(ORBSDK_OPENORBIS "${ORBSDK_BUILD}/libexec/openorbis")
# Its tools sit under a host subdirectory, which tools/make-pkg.sh resolves the same way. Exported so
# that a port calling PkgTool.Core itself does not re-derive the host name (ORB-58).
if(CMAKE_HOST_APPLE)
  set(ORBSDK_OPENORBIS_BIN "${ORBSDK_OPENORBIS}/bin/macos")
else()
  set(ORBSDK_OPENORBIS_BIN "${ORBSDK_OPENORBIS}/bin/linux")
endif()
set(CMAKE_C_COMPILER   "${ORBSDK_BIN}/orbis-clang")
set(CMAKE_CXX_COMPILER "${ORBSDK_BIN}/orbis-clang++")
set(CMAKE_ASM_COMPILER "${ORBSDK_BIN}/orbis-clang")
set(CMAKE_AR           "${ORBSDK_LLVM_BIN}/llvm-ar")
set(CMAKE_RANLIB       "${ORBSDK_LLVM_BIN}/llvm-ranlib")
set(CMAKE_LINKER       "${ORBSDK_LLVM_BIN}/ld.lld")
set(CMAKE_STRIP        "${ORBSDK_LLVM_BIN}/llvm-strip")
set(PKG_CONFIG_EXECUTABLE "${ORBSDK_BIN}/orbis-pkg-config" CACHE FILEPATH "pkg-config for the sysroot and portlibs")
# CMake keeps the compiler it detected first, so a build directory configured before orbis-clang,
# or with another SDK's orbis-clang, would go on compiling with that one.
file(GLOB _orbsdk_detected "${CMAKE_BINARY_DIR}/CMakeFiles/*/CMakeCCompiler.cmake")
foreach(_f IN LISTS _orbsdk_detected)
  file(STRINGS "${_f}" _cc REGEX "^set\\(CMAKE_C_COMPILER \"")
  if(_cc AND NOT _cc STREQUAL "set(CMAKE_C_COMPILER \"${CMAKE_C_COMPILER}\")")
    message(FATAL_ERROR "orbsdk: ${CMAKE_BINARY_DIR} was configured with another compiler (${_cc}); delete the build directory")
  endif()
endforeach()

include("${ORBSDK_SYSROOT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake")
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_SHARED_LIBRARY_C_FLAGS   "")
set(CMAKE_SHARED_LIBRARY_CXX_FLAGS "")

# --- finding things ---------------------------------------------------------------------------------
# The sysroot, then the portlibs prefix, which is also where `cmake --install` goes (decision-17).
set(CMAKE_FIND_ROOT_PATH "${ORBSDK_SYSROOT}" "${ORBSDK_PORTLIBS}")
list(APPEND CMAKE_PREFIX_PATH "${ORBSDK_PORTLIBS}")
set(CMAKE_INSTALL_PREFIX "${ORBSDK_PORTLIBS}" CACHE PATH "install prefix; orbsdk's portlibs prefix by default")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
# The portlibs' .pc files are relocatable (prefix=${pcfiledir}/../..), so no sysroot is prepended.
set(ENV{PKG_CONFIG_SYSROOT_DIR} "")
set(ENV{PKG_CONFIG_LIBDIR} "${ORBSDK_PORTLIBS}/lib/pkgconfig:${ORBSDK_SYSROOT}/usr/lib/pkgconfig")

# Every portlib must have been built on this sysroot's headers. tools/orbis-portlib.sh build passes
# ORBSDK_PORTLIBS_UNCHECKED while it rebuilds them.
if(NOT CMAKE_IN_TRY_COMPILE AND NOT ORBSDK_PORTLIBS_UNCHECKED AND "$ENV{ORBSDK_PORTLIBS_UNCHECKED}" STREQUAL "")
  file(GLOB _orbsdk_stamps "${ORBSDK_PORTLIBS}/share/orbsdk/portlibs/*.abi")
  set(_orbsdk_stale "")
  foreach(_s IN LISTS _orbsdk_stamps)
    file(STRINGS "${_s}" _abi LIMIT_COUNT 1)
    if(NOT _abi STREQUAL ORBSDK_SYSROOT_ABI)
      get_filename_component(_n "${_s}" NAME_WE)
      list(APPEND _orbsdk_stale "${_n} (${_abi})")
    endif()
  endforeach()
  if(_orbsdk_stale)
    string(JOIN ", " _orbsdk_stale ${_orbsdk_stale})
    message(FATAL_ERROR "orbsdk: portlibs built on another sysroot ABI than ${ORBSDK_SYSROOT_ABI}: ${_orbsdk_stale}. "
                        "Rebuild them: ${ORBSDK_ROOT}/tools/orbis-portlib.sh build --all")
  endif()
endif()

# The API is also cmake/Platform/Orbis.cmake's; included here too for a project that calls
# orbsdk_verify() before project(), when no platform module has been read yet.
include("${CMAKE_CURRENT_LIST_DIR}/orbsdk/package.cmake")

# --- std::abs on a float must bind to the float overload -------------------------------------------
# musl's <math.h> and libc++'s <cmath> in the wrong
# order make every float abs() truncate to int. Checked once per build directory, on this sysroot.
if(NOT ORBSDK_ABS_CHECKED AND NOT CMAKE_IN_TRY_COMPILE)
  set(_orbsdk_abs "${CMAKE_BINARY_DIR}/CMakeFiles/orbsdk-abs-check.cpp")
  file(WRITE "${_orbsdk_abs}"
    "#include <cmath>\n#include <type_traits>\n"
    "static_assert(std::is_same<decltype(std::abs(-1.5f)), float>::value, \"std::abs(float) binds to an integer overload\");\n"
    "static_assert(std::is_same<decltype(std::abs(-1.5)), double>::value, \"std::abs(double) binds to an integer overload\");\n")
  execute_process(
    COMMAND "${CMAKE_CXX_COMPILER}" -std=c++17 -fsyntax-only "${_orbsdk_abs}"
    RESULT_VARIABLE _rc OUTPUT_VARIABLE _out ERROR_VARIABLE _out)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "orbsdk: std::abs on a float does not resolve to a float overload on ${ORBSDK_SYSROOT}:\n${_out}")
  endif()
  set(ORBSDK_ABS_CHECKED TRUE CACHE INTERNAL "std::abs(float) resolves correctly")
endif()

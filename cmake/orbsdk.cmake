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
  if(NOT ORBSDK_TARGET STREQUAL "orbis")
    message(FATAL_ERROR "orbsdk: ${ORBSDK_BUILD} is an SDK for orbis, and ORBSDK_TARGET is ${ORBSDK_TARGET}")
  endif()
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
_orbsdk_default(ORBSDK_SYSROOT    ORBSDK_SYSROOT    "${ORBSDK_BUILD}/sysroot")
_orbsdk_default(ORBSDK_PORTLIBS   ORBSDK_PORTLIBS   "${ORBSDK_BUILD}/portlibs")
# try_compile projects re-read this file without the outer -D values.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES
     ORBSDK_TARGET ORBSDK_ROOT ORBSDK_BUILD ORBSDK_SYSROOT ORBSDK_PORTLIBS)

if(NOT EXISTS "${ORBSDK_SYSROOT}/.orbsdk-sysroot")
  message(FATAL_ERROR "orbsdk: no sysroot at ${ORBSDK_SYSROOT}; run scripts/build-sysroot.sh")
endif()
set(CMAKE_SYSROOT "${ORBSDK_SYSROOT}")

# --- the compiler: orbis-clang and its config file --------------------------------------------------
set(ORBSDK_BIN "${ORBSDK_BUILD}/bin")
if(NOT EXISTS "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang")
  message(FATAL_ERROR "orbsdk: no ${ORBSDK_TARGET}-clang in ${ORBSDK_BIN}; run scripts/build-sysroot.sh")
endif()
set(ORBSDK_LLVM_BIN "${ORBSDK_BIN}/llvm/bin")
# PkgTool.Core, built from orbsdk's LibOrbisPkg fork (scripts/build-pkgtool.sh, ORB-79.3.2), at the same
# path in a checkout's build and an installed root. Exported so a port calling it itself does not
# re-derive the path.
set(ORBSDK_PKGTOOL "${ORBSDK_BUILD}/libexec/liborbispkg/PkgTool.Core")
# ⚠ DEPRECATED ALIASES, kept only because sonic3air's orbsdk branch still finds PkgTool.Core through
# ORBSDK_OPENORBIS_BIN and passes ORBSDK_OPENORBIS as make-pkg.sh --sdk. Both name the directory
# PkgTool.Core is in now; neither points at anything from the predecessor SDK. Remove with that fork's
# migration to ORBSDK_PKGTOOL.
get_filename_component(ORBSDK_OPENORBIS_BIN "${ORBSDK_PKGTOOL}" DIRECTORY)
set(ORBSDK_OPENORBIS "${ORBSDK_OPENORBIS_BIN}")
set(CMAKE_C_COMPILER   "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang")
set(CMAKE_CXX_COMPILER "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang++")
set(CMAKE_ASM_COMPILER "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang")
set(CMAKE_AR           "${ORBSDK_LLVM_BIN}/llvm-ar")
set(CMAKE_RANLIB       "${ORBSDK_LLVM_BIN}/llvm-ranlib")
set(CMAKE_LINKER       "${ORBSDK_LLVM_BIN}/ld.lld")
set(CMAKE_STRIP        "${ORBSDK_LLVM_BIN}/llvm-strip")
set(PKG_CONFIG_EXECUTABLE "${ORBSDK_BIN}/${ORBSDK_TARGET}-pkg-config" CACHE FILEPATH "pkg-config for the sysroot and portlibs")
# CMake keeps the compiler it detected first, so a build directory configured before orbis-clang,
# or with another SDK's orbis-clang, would go on compiling with that one.
file(GLOB _orbsdk_detected "${CMAKE_BINARY_DIR}/CMakeFiles/*/CMakeCCompiler.cmake")
foreach(_f IN LISTS _orbsdk_detected)
  file(STRINGS "${_f}" _cc REGEX "^set\\(CMAKE_C_COMPILER \"")
  if(_cc AND NOT _cc STREQUAL "set(CMAKE_C_COMPILER \"${CMAKE_C_COMPILER}\")")
    message(FATAL_ERROR "orbsdk: ${CMAKE_BINARY_DIR} was configured with another compiler (${_cc}); delete the build directory")
  endif()
endforeach()

# --- what the sysroot tells CMake about itself ------------------------------------------------------
# Generated by scripts/build-sysroot.sh, so it exists only after that has run. It carries
# ORBSDK_SYSROOT_ABI, which the stale-portlib check below compares against, and
# ORBSDK_SYSROOT_WHOLE_ARCHIVE, which nothing reads any more (ORB-57).
include("${ORBSDK_SYSROOT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake")

# --- there are no shared libraries on this platform -------------------------------------------------
# A program is one static image. A loadable .prx is not built through add_library(SHARED) at all -
# it is linked by calling orbis-clang -shared directly, which selects orbis-module.cfg (see
# tests/retroarch/cores.sh and tests/g1-smoke/build.sh). So forcing BUILD_SHARED_LIBS off stops a
# port's own option() defaulting it on, and blanking the two SHARED_LIBRARY flag variables stops
# CMake adding the host toolchain's -dynamiclib spelling to any target it still thinks is shared.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_SHARED_LIBRARY_C_FLAGS   "")
set(CMAKE_SHARED_LIBRARY_CXX_FLAGS "")

# Without the runtime libraries (prospero's sysroot, until phase 5.3) no program links, so CMake tests the
# compiler alone.
if(NOT EXISTS "${ORBSDK_SYSROOT}/usr/lib/liborbis.a")
  set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
endif()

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
  set(_orbsdk_foreign "")
  foreach(_s IN LISTS _orbsdk_stamps)
    file(STRINGS "${_s}" _abi LIMIT_COUNT 1)
    # A stamp without a target is from before ORB-96, when there was one.
    file(STRINGS "${_s}" _tgt REGEX "^target: ")
    string(REPLACE "target: " "" _tgt "${_tgt}")
    if(_tgt STREQUAL "")
      set(_tgt orbis)
    endif()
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

# --- std::abs on a float must bind to the float overload -------------------------------------------
# The trap: a <math.h> and libc++'s <cmath> included in the wrong order make every float abs()
# truncate to int. It was musl's <math.h> that did it; the sysroot's is FreeBSD/SunPro's since
# ORB-58, so this is now a regression check rather than a live workaround. Checked once per build
# directory, on this sysroot. A sysroot without libc++ yet (prospero's, until phase 5.3) can only build C.
if(NOT ORBSDK_ABS_CHECKED AND NOT CMAKE_IN_TRY_COMPILE AND EXISTS "${ORBSDK_SYSROOT}/usr/include/c++/v1/cmath")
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

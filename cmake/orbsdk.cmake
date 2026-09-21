# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# CMake toolchain file for the PlayStation 4 on orbsdk's assembled sysroot. ORB-11.
#
#   cmake -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake ...
#
# The compiler finds headers and libraries through CMAKE_SYSROOT alone: no -isysroot, no -isystem
# order. The sysroot comes from scripts/build-sysroot.sh. The API for programs (orbsdk_verify,
# ps4_create_eboot, ps4_create_pkg) is cmake/orbsdk/package.cmake (ORB-41, doc-12).

set(CMAKE_SYSTEM_NAME      Generic)
set(CMAKE_SYSTEM_VERSION   1)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(PS4 TRUE)
set(ORBIS TRUE)

# --- where things are: the same defaults as scripts/env.sh ----------------------------------------
if(NOT DEFINED ORBSDK_ROOT)
  get_filename_component(ORBSDK_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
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
_orbsdk_default(ORBSDK_BUILD      ORBIS_BUILD       "${ORBSDK_ROOT}/build")
_orbsdk_default(ORBSDK_SYSROOT    ORBSDK_SYSROOT    "${ORBSDK_BUILD}/sysroot")
_orbsdk_default(ORBSDK_PORTLIBS   ORBSDK_PORTLIBS   "${ORBSDK_BUILD}/portlibs")
_orbsdk_default(ORBSDK_CACHE      ORBIS_CACHE       "$ENV{HOME}/.orbis")
_orbsdk_default(OO_PS4_TOOLCHAIN  OO_PS4_TOOLCHAIN  "$ENV{HOME}/.local/opt/openorbis")
# try_compile projects re-read this file without the outer -D values.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES
     ORBSDK_ROOT ORBSDK_SYSROOT ORBSDK_PORTLIBS ORBSDK_CACHE OO_PS4_TOOLCHAIN)

if(NOT EXISTS "${ORBSDK_SYSROOT}/.orbsdk-sysroot")
  message(FATAL_ERROR "orbsdk: no sysroot at ${ORBSDK_SYSROOT}; run scripts/build-sysroot.sh")
endif()
set(CMAKE_SYSROOT "${ORBSDK_SYSROOT}")

# --- the pinned compiler ---------------------------------------------------------------------------
file(READ "${ORBSDK_ROOT}/llvm.lock" _orbsdk_lock)
string(REGEX MATCH "\nversion: *([0-9.]+)" _m "${_orbsdk_lock}")
set(ORBSDK_LLVM_VERSION "${CMAKE_MATCH_1}")
if(CMAKE_HOST_APPLE AND CMAKE_HOST_SYSTEM_PROCESSOR MATCHES "arm64|aarch64")
  set(_orbsdk_host macos-arm64)
elseif(CMAKE_HOST_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64")
  set(_orbsdk_host linux-x64)
else()
  set(_orbsdk_host linux-arm64)
endif()
set(ORBSDK_LLVM_BIN "${ORBSDK_CACHE}/llvm/${ORBSDK_LLVM_VERSION}/${_orbsdk_host}/bin")
if(NOT EXISTS "${ORBSDK_LLVM_BIN}/clang++")
  message(FATAL_ERROR "orbsdk: no pinned LLVM ${ORBSDK_LLVM_VERSION} at ${ORBSDK_LLVM_BIN}; run scripts/fetch-llvm.sh")
endif()
set(CMAKE_C_COMPILER   "${ORBSDK_LLVM_BIN}/clang")
set(CMAKE_CXX_COMPILER "${ORBSDK_LLVM_BIN}/clang++")
set(CMAKE_ASM_COMPILER "${ORBSDK_LLVM_BIN}/clang")
set(CMAKE_AR           "${ORBSDK_LLVM_BIN}/llvm-ar")
set(CMAKE_RANLIB       "${ORBSDK_LLVM_BIN}/llvm-ranlib")
set(CMAKE_LINKER       "${ORBSDK_LLVM_BIN}/ld.lld")
set(CMAKE_STRIP        "${ORBSDK_LLVM_BIN}/llvm-strip")
set(CMAKE_C_COMPILER_TARGET   x86_64-unknown-freebsd11)   # decision-15
set(CMAKE_CXX_COMPILER_TARGET x86_64-unknown-freebsd11)
set(CMAKE_ASM_COMPILER_TARGET x86_64-unknown-freebsd11)

# --- compile ----------------------------------------------------------------------------------------
set(_orbsdk_common "-fPIC -funwind-tables -D__PS4__ -DPS4 -DORBIS -D__ORBIS__ -D_BSD_SOURCE=1")
set(CMAKE_C_FLAGS_INIT   "${_orbsdk_common}")
set(CMAKE_ASM_FLAGS_INIT "${_orbsdk_common}")
# orbis_prefix.h is the overlay's forced include for C++ (sysroot/headers).
set(CMAKE_CXX_FLAGS_INIT "${_orbsdk_common} -include orbis_prefix.h")

# --- link -------------------------------------------------------------------------------------------
include("${ORBSDK_SYSROOT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake")
set(_orbsdk_lib "${ORBSDK_SYSROOT}/usr/lib")
file(GLOB _orbsdk_libc16 "${_orbsdk_lib}/libc16/libc16_*.o")
list(SORT _orbsdk_libc16)
string(JOIN " " _orbsdk_libc16 ${_orbsdk_libc16})
set(CMAKE_EXE_LINKER_FLAGS_INIT
  "-nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64 -Wl,--script=${_orbsdk_lib}/ldscripts/orbis.ld -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr -Wl,--no-rosegment -L${_orbsdk_lib} -Wl,--whole-archive ${ORBSDK_SYSROOT_WHOLE_ARCHIVE} -Wl,--no-whole-archive ${_orbsdk_libc16}")
set(CMAKE_C_STANDARD_LIBRARIES   "-lorbis -lc++ -lc++abi -lunwind -lc -lkernel -Wl,--push-state,--as-needed -lSceRandom -lSceSysmodule -Wl,--pop-state ${_orbsdk_lib}/crt1.o")
set(CMAKE_CXX_STANDARD_LIBRARIES "${CMAKE_C_STANDARD_LIBRARIES}")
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
  separate_arguments(_orbsdk_abs_flags NATIVE_COMMAND "${CMAKE_CXX_FLAGS_INIT}")
  execute_process(
    COMMAND "${CMAKE_CXX_COMPILER}" --target=x86_64-unknown-freebsd11 --sysroot=${ORBSDK_SYSROOT}
            ${_orbsdk_abs_flags} -std=c++17 -fsyntax-only "${_orbsdk_abs}"
    RESULT_VARIABLE _rc OUTPUT_VARIABLE _out ERROR_VARIABLE _out)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "orbsdk: std::abs on a float does not resolve to a float overload on ${ORBSDK_SYSROOT}:\n${_out}")
  endif()
  set(ORBSDK_ABS_CHECKED TRUE CACHE INTERNAL "std::abs(float) resolves correctly")
endif()

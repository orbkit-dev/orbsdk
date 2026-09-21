# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# CMake toolchain file for the PlayStation 4 on orbsdk's assembled sysroot. ORB-11.
#
#   cmake -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake [-DORBSDK_ABI=narrow|wide] ...
#
# Unlike cmake/orbsdk-runtimes.cmake, which wraps the kit's toolchain file, this one does not include
# it. The compiler finds headers and libraries through CMAKE_SYSROOT alone: no -isysroot, no -isystem
# order. The sysroot comes from scripts/build-sysroot.sh. The kit's two API modules, orbis-compat.cmake
# (orbis_compat_verify) and ps4-package.cmake (ps4_create_pkg), are included so that existing ports see
# the same functions.

set(CMAKE_SYSTEM_NAME      Generic)
set(CMAKE_SYSTEM_VERSION   1)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(PS4 TRUE)
set(ORBIS TRUE)

# --- where things are: the same defaults as scripts/env.sh ----------------------------------------
if(NOT DEFINED ORBSDK_ROOT)
  get_filename_component(ORBSDK_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
endif()
if(NOT ORBSDK_ABI)
  if(DEFINED ENV{ORBSDK_ABI} AND NOT "$ENV{ORBSDK_ABI}" STREQUAL "")
    set(ORBSDK_ABI "$ENV{ORBSDK_ABI}")
  else()
    set(ORBSDK_ABI narrow)
  endif()
endif()
if(NOT ORBSDK_ABI MATCHES "^(narrow|wide)$")
  message(FATAL_ERROR "orbsdk: ORBSDK_ABI is narrow or wide (got '${ORBSDK_ABI}')")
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
get_filename_component(_orbsdk_ports "${ORBSDK_ROOT}/.." ABSOLUTE)
_orbsdk_default(ORBSDK_BUILD      ORBIS_BUILD       "${ORBSDK_ROOT}/build")
_orbsdk_default(ORBSDK_SYSROOT    ORBSDK_SYSROOT    "${ORBSDK_BUILD}/sysroot-${ORBSDK_ABI}")
_orbsdk_default(ORBSDK_CACHE      ORBIS_CACHE       "$ENV{HOME}/.orbis")
_orbsdk_default(OO_PS4_TOOLCHAIN  OO_PS4_TOOLCHAIN  "$ENV{HOME}/.local/opt/openorbis")
_orbsdk_default(ORBIS_COMPAT_DIR  ORBIS_COMPAT_DIR  "${_orbsdk_ports}/orbis-compat")
_orbsdk_default(ORBIS_KIT_DIR     ORBIS_KIT_DIR     "${_orbsdk_ports}/orbis-porting-kit")
# try_compile projects re-read this file without the outer -D values.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES
     ORBSDK_ROOT ORBSDK_ABI ORBSDK_SYSROOT ORBSDK_CACHE OO_PS4_TOOLCHAIN ORBIS_COMPAT_DIR ORBIS_KIT_DIR)

if(NOT EXISTS "${ORBSDK_SYSROOT}/.orbsdk-${ORBSDK_ABI}")
  message(FATAL_ERROR "orbsdk: no ${ORBSDK_ABI} sysroot at ${ORBSDK_SYSROOT}; run "
                      "scripts/build-sysroot.sh --abi ${ORBSDK_ABI}")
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
# orbis_prefix.h is the overlay's forced include for C++, as in the kit's toolchain file.
set(CMAKE_CXX_FLAGS_INIT "${_orbsdk_common} -include orbis_prefix.h")

# --- link -------------------------------------------------------------------------------------------
include("${ORBSDK_SYSROOT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake")
set(_orbsdk_lib "${ORBSDK_SYSROOT}/usr/lib")
file(GLOB _orbsdk_libc16 "${_orbsdk_lib}/libc16/libc16_*.o")
list(SORT _orbsdk_libc16)
string(JOIN " " _orbsdk_libc16 ${_orbsdk_libc16})
set(_orbsdk_runtime "")
if(EXISTS "${_orbsdk_lib}/liborbis-runtime.a")
  set(_orbsdk_runtime "${_orbsdk_lib}/liborbis-runtime.a")
endif()
set(CMAKE_EXE_LINKER_FLAGS_INIT
  "-nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64 -Wl,--script=${_orbsdk_lib}/ldscripts/orbis.ld -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr -Wl,--no-rosegment -L${_orbsdk_lib} -Wl,--whole-archive ${ORBSDK_SYSROOT_WHOLE_ARCHIVE} -Wl,--no-whole-archive ${_orbsdk_libc16} ${_orbsdk_runtime}")
set(CMAKE_C_STANDARD_LIBRARIES   "-lc++ -lc++abi -lunwind -lc -lkernel ${_orbsdk_lib}/crt1.o")
set(CMAKE_CXX_STANDARD_LIBRARIES "${CMAKE_C_STANDARD_LIBRARIES}")
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_SHARED_LIBRARY_C_FLAGS   "")
set(CMAKE_SHARED_LIBRARY_CXX_FLAGS "")

# --- finding things ---------------------------------------------------------------------------------
set(CMAKE_FIND_ROOT_PATH "${ORBSDK_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(ENV{PKG_CONFIG_SYSROOT_DIR} "${ORBSDK_SYSROOT}")
set(ENV{PKG_CONFIG_LIBDIR} "${ORBSDK_SYSROOT}/usr/lib/pkgconfig")

# Explicit include directories into the overlay or SDK tree are dropped at the end of each directory (doc-10).
list(APPEND CMAKE_PROJECT_INCLUDE "${CMAKE_CURRENT_LIST_DIR}/orbsdk/strip-tree-includes.cmake")

# --- the kit's API for ports: orbis_compat_verify, ps4_create_eboot, ps4_create_pkg -------------------
if(CMAKE_HOST_APPLE)
  set(OO_PS4_BINDIR "${OO_PS4_TOOLCHAIN}/bin/macos")
else()
  set(OO_PS4_BINDIR "${OO_PS4_TOOLCHAIN}/bin/linux")
endif()
include("${ORBIS_KIT_DIR}/cmake/orbis-compat.cmake")
orbis_compat_locate()
if(NOT COMMAND ps4_create_eboot)
  function(ps4_create_eboot target)
    find_program(PS4_CREATE_FSELF NAMES create-fself create-fself-macos PATHS "${OO_PS4_BINDIR}" NO_DEFAULT_PATH)
    if(NOT PS4_CREATE_FSELF)
      message(FATAL_ERROR "orbsdk: create-fself not found in ${OO_PS4_BINDIR}")
    endif()
    add_custom_command(TARGET ${target} POST_BUILD
      COMMAND "${CMAKE_COMMAND}" -E env "OO_PS4_TOOLCHAIN=${OO_PS4_TOOLCHAIN}" "${PS4_CREATE_FSELF}"
              -in=$<TARGET_FILE:${target}>
              -out=$<TARGET_FILE_DIR:${target}>/${target}.oelf
              --eboot $<TARGET_FILE_DIR:${target}>/eboot.bin
              --paid 0x3800000000000011
      COMMENT "create-fself: ${target} -> eboot.bin")
  endfunction()
endif()
include("${ORBIS_KIT_DIR}/cmake/ps4-package.cmake")

# --- std::abs on a float must bind to the float overload -------------------------------------------
# The trap the kit's toolchain file guards against: musl's <math.h> and libc++'s <cmath> in the wrong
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

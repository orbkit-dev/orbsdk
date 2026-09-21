# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# The predecessor kit's toolchain file, with the C++ runtime replaced by orbsdk's. ORB-1.
#
# This is a transitional file. It exists so that an existing port can be built against the libc++
# this repository builds, without editing the kit, while the rest of the kit is still in use. It is
# deleted when the clang config file replaces the toolchain file (decision-5).
#
# Set before including:
#   ORBSDK_ABI   narrow | wide   which runtimes prefix to use. See scripts/build-runtimes.sh --abi.
#                                ⚠ It must match every other object in the link. Today Mesa is built
#                                wide, so a port that links Mesa uses wide until Mesa is rebuilt.
#   ORBSDK_ROOT                  this repository (default: the directory above this file)
#
# What changes relative to the kit, and nothing else:
#   1. C and C++ see sysroot/headers ahead of the overlay; narrow also sees sysroot/headers-narrow.
#   2. C++ sees orbsdk's libc++ headers and not the SDK's libc++ 11, via -nostdinc++.
#   3. The link uses orbsdk's libc++.a, libc++abi.a and libunwind.a instead of -lc++.
#   4. For narrow, the overlay's stat interposers are removed from the link, because they translate
#      into the wide layout. For wide they stay, because the wide layout needs them.

if(NOT DEFINED ORBSDK_ROOT)
  get_filename_component(ORBSDK_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
endif()
if(NOT DEFINED ORBSDK_ABI)
  set(ORBSDK_ABI "$ENV{ORBSDK_ABI}")
endif()
if(NOT ORBSDK_ABI MATCHES "^(narrow|wide)$")
  message(FATAL_ERROR "orbsdk-runtimes: set ORBSDK_ABI to narrow or wide (got '${ORBSDK_ABI}')")
endif()

set(ORBSDK_PREFIX "${ORBSDK_ROOT}/build/prefix-${ORBSDK_ABI}")
foreach(_lib libc++.a libc++abi.a libunwind.a)
  if(NOT EXISTS "${ORBSDK_PREFIX}/lib/${_lib}")
    message(FATAL_ERROR "orbsdk-runtimes: ${ORBSDK_PREFIX}/lib/${_lib} is missing; run "
                        "scripts/build-runtimes.sh --abi ${ORBSDK_ABI}")
  endif()
endforeach()

# --- 0: the compiler is the pinned one, not the host's --------------------------------------
#
# ⚠ The kit's file does `find_program(CMAKE_CXX_COMPILER NAMES clang++ REQUIRED)`, which finds
# whatever clang is first on PATH — Homebrew's, 23.1.1 on this machine. The first builds through
# this wrapper, including the one that passed ORB-1 4a on hardware, were therefore compiled by
# clang 23 against libc++ 22 headers, which is precisely the mixing of compiler generations
# decision-8 exists to end. find_program skips its search when the variable is already set, so
# setting them here, before the include, is enough.
file(READ "${ORBSDK_ROOT}/llvm.lock" _lock)
string(REGEX MATCH "\nversion: *([0-9.]+)" _m "${_lock}")
set(ORBSDK_LLVM_VERSION "${CMAKE_MATCH_1}")
if(CMAKE_HOST_APPLE AND CMAKE_HOST_SYSTEM_PROCESSOR MATCHES "arm64|aarch64")
  set(_host macos-arm64)
elseif(CMAKE_HOST_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64")
  set(_host linux-x64)
else()
  set(_host linux-arm64)
endif()
set(ORBSDK_LLVM_BIN "$ENV{HOME}/.orbis/llvm/${ORBSDK_LLVM_VERSION}/${_host}/bin")
if(NOT EXISTS "${ORBSDK_LLVM_BIN}/clang++")
  message(FATAL_ERROR "orbsdk-runtimes: no pinned LLVM ${ORBSDK_LLVM_VERSION} at ${ORBSDK_LLVM_BIN}; "
                      "run scripts/fetch-llvm.sh")
endif()
set(CMAKE_C_COMPILER   "${ORBSDK_LLVM_BIN}/clang")
set(CMAKE_CXX_COMPILER "${ORBSDK_LLVM_BIN}/clang++")
set(CMAKE_ASM_COMPILER "${ORBSDK_LLVM_BIN}/clang")
set(CMAKE_AR           "${ORBSDK_LLVM_BIN}/llvm-ar")
set(CMAKE_RANLIB       "${ORBSDK_LLVM_BIN}/llvm-ranlib")
set(CMAKE_LINKER       "${ORBSDK_LLVM_BIN}/ld.lld")
set(CMAKE_STRIP        "${ORBSDK_LLVM_BIN}/llvm-strip")

# The kit's file resolves ORBIS_KIT_DIR from its own location, so it is included by absolute path.
if(NOT DEFINED ORBIS_KIT_DIR)
  set(ORBIS_KIT_DIR "$ENV{ORBIS_KIT_DIR}")
endif()
if(NOT EXISTS "${ORBIS_KIT_DIR}/cmake/ps4-openorbis.cmake")
  message(FATAL_ERROR "orbsdk-runtimes: no kit toolchain at ${ORBIS_KIT_DIR}/cmake/ps4-openorbis.cmake")
endif()
include("${ORBIS_KIT_DIR}/cmake/ps4-openorbis.cmake")
if(NOT CMAKE_CXX_COMPILER STREQUAL "${ORBSDK_LLVM_BIN}/clang++")
  message(FATAL_ERROR "orbsdk-runtimes: the kit replaced the compiler with ${CMAKE_CXX_COMPILER}; "
                      "the pinned one is ${ORBSDK_LLVM_BIN}/clang++")
endif()

# --- the triple (decision-15) -------------------------------------------------------------
#
# The kit sets PS4_TARGET_TRIPLE to x86_64-pc-freebsd12-elf unconditionally and bakes it into every
# flag string, so it is replaced after the include rather than set before it. Idempotent, like the
# rest: a flag string that already names the new triple is left alone.
set(ORBSDK_TRIPLE "x86_64-unknown-freebsd11")
set(_kit_triple "x86_64-pc-freebsd12-elf")
foreach(_v CMAKE_C_FLAGS_INIT CMAKE_CXX_FLAGS_INIT CMAKE_ASM_FLAGS_INIT
           CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT CMAKE_MODULE_LINKER_FLAGS_INIT)
  string(REPLACE "--target=${_kit_triple}" "--target=${ORBSDK_TRIPLE}" ${_v} "${${_v}}")
endforeach()
set(CMAKE_C_COMPILER_TARGET   "${ORBSDK_TRIPLE}")
set(CMAKE_CXX_COMPILER_TARGET "${ORBSDK_TRIPLE}")
set(CMAKE_ASM_COMPILER_TARGET "${ORBSDK_TRIPLE}")
set(PS4_TARGET_TRIPLE         "${ORBSDK_TRIPLE}")
if(CMAKE_CXX_FLAGS_INIT MATCHES "freebsd12")
  message(FATAL_ERROR "orbsdk-runtimes: the kit's triple survived in CMAKE_CXX_FLAGS_INIT:\n  ${CMAKE_CXX_FLAGS_INIT}")
endif()

# --- 1 and 2: include order ----------------------------------------------------

set(_orbsdk_hdrs "-isystem ${ORBSDK_ROOT}/sysroot/headers")
if(ORBSDK_ABI STREQUAL "narrow")
  set(_orbsdk_hdrs "-isystem ${ORBSDK_ROOT}/sysroot/headers-narrow ${_orbsdk_hdrs}")
endif()

# Matched by pattern, not by the literal path: inside try_compile CMake drops -D entries and the
# kit re-derives OO_PS4_TOOLCHAIN from the environment, which can spell the same directory
# differently. A literal match fails there and aborts every configure check.
#
# ⚠ AND EVERY EDIT BELOW IS IDEMPOTENT. CMake reads a toolchain file more than once — once per
# try_compile — and some of the variables it touches arrive already carrying the previous pass's
# result. Each edit therefore checks whether it has been made before, and fails only when the
# kit's value is neither the original nor already edited: that is the kit changing under us.
set(_sdk_cxx_re "-isystem [^ ]*/include/c\\+\\+/v1")
set(_ours_cxx "-isystem ${ORBSDK_PREFIX}/include/c++/v1")
string(FIND "${CMAKE_CXX_FLAGS_INIT}" "${_ours_cxx}" _done)
if(_done EQUAL -1)
  if(NOT CMAKE_CXX_FLAGS_INIT MATCHES "${_sdk_cxx_re}")
    message(FATAL_ERROR "orbsdk-runtimes: the kit's C++ flags have no '-isystem .../include/c++/v1' "
                        "and are not already edited:\n  ${CMAKE_CXX_FLAGS_INIT}")
  endif()
  string(REGEX REPLACE "${_sdk_cxx_re}" "-nostdinc++ ${_ours_cxx} ${_orbsdk_hdrs}"
         CMAKE_CXX_FLAGS_INIT "${CMAKE_CXX_FLAGS_INIT}")
endif()

# C and ASM: our headers go ahead of the overlay's. The overlay's include flag is the anchor.
set(_compat_inc "-isystem ${ORBIS_COMPAT_DIR}/include")
foreach(_v CMAKE_C_FLAGS_INIT CMAKE_ASM_FLAGS_INIT)
  string(FIND "${${_v}}" "${_orbsdk_hdrs} ${_compat_inc}" _done)
  if(_done EQUAL -1)
    string(FIND "${${_v}}" "${_compat_inc}" _at)
    if(_at EQUAL -1)
      message(FATAL_ERROR "orbsdk-runtimes: ${_v} has no '${_compat_inc}' to anchor on:\n  ${${_v}}")
    endif()
    string(REPLACE "${_compat_inc}" "${_orbsdk_hdrs} ${_compat_inc}" ${_v} "${${_v}}")
  endif()
endforeach()

# --- 3: the C++ runtime on the link line -----------------------------------------------------
#
# Ahead of -lc: libc++ and libunwind need libc, so libc must come after them.
set(_orbsdk_rt "${ORBSDK_PREFIX}/lib/libc++.a ${ORBSDK_PREFIX}/lib/libc++abi.a ${ORBSDK_PREFIX}/lib/libunwind.a")
string(FIND "${CMAKE_CXX_STANDARD_LIBRARIES}" "${ORBSDK_PREFIX}/lib/libc++.a" _done)
if(_done EQUAL -1)
  string(FIND "${CMAKE_CXX_STANDARD_LIBRARIES}" "-lc++" _at)
  if(_at EQUAL -1)
    message(FATAL_ERROR "orbsdk-runtimes: the kit's standard libraries have no -lc++ and are not "
                        "already edited:\n  '${CMAKE_CXX_STANDARD_LIBRARIES}'")
  endif()
  string(REPLACE " -lc++" "" _std "${CMAKE_CXX_STANDARD_LIBRARIES}")
  set(CMAKE_CXX_STANDARD_LIBRARIES "${_orbsdk_rt} ${_std}")
  set(CMAKE_C_STANDARD_LIBRARIES   "${_orbsdk_rt} ${_std}")
endif()

# --- 4: the overlay, trimmed for narrow ------------------------------------------------------
if(ORBSDK_ABI STREQUAL "narrow")
  set(_trimmed "${CMAKE_BINARY_DIR}/orbsdk/liborbis-compat-narrow.a")
  if(NOT EXISTS "${_trimmed}")
    file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/orbsdk/stage")
    execute_process(COMMAND "${CMAKE_AR}" x "${ORBIS_COMPAT_LIBRARY}"
                    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/orbsdk/stage" RESULT_VARIABLE _rc)
    file(REMOVE "${CMAKE_BINARY_DIR}/orbsdk/stage/orbis_stat.o")
    file(GLOB _objs "${CMAKE_BINARY_DIR}/orbsdk/stage/*.o")
    execute_process(COMMAND "${CMAKE_AR}" rcs "${_trimmed}" ${_objs} RESULT_VARIABLE _rc2)
    if(NOT _rc EQUAL 0 OR NOT _rc2 EQUAL 0)
      message(FATAL_ERROR "orbsdk-runtimes: could not build ${_trimmed}")
    endif()
  endif()
  # ⚠ And put back the two jobs orbis_stat.o did that were NOT layout translation: the only working
  # lstat and fstatat in the program (the SDK's libc.a stubs both to ENOSYS), and anchoring relative
  # paths for stat the way orbis_paths.o anchors them for open. Measured on hardware 2026-09-21:
  # without this, OpenGothic ran but its load menu showed no save games — they were written through
  # an anchored open and looked for through an unanchored stat. Inside the same --whole-archive span,
  # so these definitions win over libc.a's.
  set(_transitional "${ORBSDK_PREFIX}/lib/liborbsdk-transitional.a")
  if(NOT EXISTS "${_transitional}")
    message(FATAL_ERROR "orbsdk-runtimes: ${_transitional} is missing; run "
                        "scripts/build-runtimes.sh --abi narrow")
  endif()
  string(FIND "${CMAKE_EXE_LINKER_FLAGS_INIT}" "${_transitional}" _done)
  if(_done EQUAL -1)
    string(REPLACE "${ORBIS_COMPAT_LIBRARY}" "${_trimmed} ${_transitional}"
           CMAKE_EXE_LINKER_FLAGS_INIT "${CMAKE_EXE_LINKER_FLAGS_INIT}")
  endif()
endif()

# --- 4b: the libc.a members that compiled Linux's signal values in, both ABIs --------------------
#
# Replacements for signal, siginterrupt, the block/restore helpers, sigaddset and friends and the
# realtime range (sysroot/transitional/orbis_signal.c, ORB-34). In the --whole-archive span beside
# the overlay, so they win over libc.a's.
set(_signal "${ORBSDK_PREFIX}/lib/liborbsdk-signal.a")
if(NOT EXISTS "${_signal}")
  message(FATAL_ERROR "orbsdk-runtimes: ${_signal} is missing; run "
                      "scripts/build-runtimes.sh --abi ${ORBSDK_ABI}")
endif()
string(FIND "${CMAKE_EXE_LINKER_FLAGS_INIT}" "${_signal}" _sdone)
if(_sdone EQUAL -1)
  if(ORBSDK_ABI STREQUAL "narrow")
    set(_after "${_transitional}")
  else()
    set(_after "${ORBIS_COMPAT_LIBRARY}")
  endif()
  string(FIND "${CMAKE_EXE_LINKER_FLAGS_INIT}" "${_after}" _at)
  if(_at EQUAL -1)
    message(FATAL_ERROR "orbsdk-runtimes: the link flags do not name ${_after}:\n  '${CMAKE_EXE_LINKER_FLAGS_INIT}'")
  endif()
  string(REPLACE "${_after}" "${_after} ${_signal}" CMAKE_EXE_LINKER_FLAGS_INIT "${CMAKE_EXE_LINKER_FLAGS_INIT}")
endif()

# --- 5: prioritised constructors ---------------------------------------------------------------
#
# ⚠ THE KIT'S LINKER SCRIPT DROPS EVERY CONSTRUCTOR THAT HAS A PRIORITY. Its rule is
#
#     .init_array : { *(.init_array); }
#
# which matches the bare name only. A constructor declared with __attribute__((init_priority(N)))
# lands in .init_array.N, matches nothing, and lld places it as an orphan output section of its own —
# outside the .init_array the loader and crt walk. It is linked, and it never runs.
#
# libc++ 22 constructs std::cout, cerr and clog from .init_array.100. Measured on hardware
# 2026-09-21: OpenGothic on this runtime crashed with SIGSEGV in basic_ostream::sentry::sentry at
# `mov rax, [rax-0x18]` with rax 0 — the vptr of a stream that was never constructed. The SDK's
# libc++ 11 put the same constructor in plain .init_array, which is why this never showed before; no
# earlier build of this port carried a prioritised constructor at all. It is the same class of
# defect the kit's script already documents for .tdata.* — a rule that matches the bare name only.
#
# The script is the SDK's link.x plus two lines and is GPL-3.0 (see ORB-4), so it is not copied into
# this repository. It is rewritten at configure time into the build directory, and the rewrite is
# checked: if the kit's rule ever changes, this refuses rather than silently doing nothing.
set(_kit_ld "${ORBIS_KIT_DIR}/cmake/orbis-tls.ld")
set(_our_ld "${CMAKE_BINARY_DIR}/orbsdk/orbis-tls.ld")
file(READ "${_kit_ld}" _ld)
set(_bare_rule "\t.init_array : {\n\t\t*(.init_array);\n\t}")
string(FIND "${_ld}" "${_bare_rule}" _at)
if(_at EQUAL -1)
  message(FATAL_ERROR "orbsdk-runtimes: ${_kit_ld} no longer has the bare .init_array rule this "
                      "file rewrites; check whether the kit fixed it, and update or remove this block")
endif()
# Ascending priority first, so .init_array.100 runs before ordinary constructors that may use cout.
string(REPLACE "${_bare_rule}"
  "\t.init_array : {\n\t\tKEEP(*(SORT_BY_INIT_PRIORITY(.init_array.*)))\n\t\tKEEP(*(.init_array))\n\t}"
  _ld "${_ld}")
file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/orbsdk")
file(WRITE "${_our_ld}" "${_ld}")
foreach(_v CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT CMAKE_MODULE_LINKER_FLAGS_INIT)
  string(REPLACE "--script=${_kit_ld}" "--script=${_our_ld}" ${_v} "${${_v}}")
endforeach()
string(FIND "${CMAKE_EXE_LINKER_FLAGS_INIT}" "--script=${_our_ld}" _at)
if(_at EQUAL -1)
  message(FATAL_ERROR "orbsdk-runtimes: could not redirect the link to ${_our_ld}; the kit's link "
                      "flags do not name --script=${_kit_ld}:\n  ${CMAKE_EXE_LINKER_FLAGS_INIT}")
endif()

# --- the std::abs guard, re-run against the runtime actually in use ---------------------------
#
# The kit's file ran it during the include above, against the SDK's libc++ headers. That guard
# caught thirty-seven truncating std::abs calls in this very port once, so it is run again here
# against the headers the build now uses rather than trusted from the other library.
if(NOT CMAKE_IN_TRY_COMPILE)
  set(_src "${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/orbsdk-abs-check.cpp")
  file(WRITE "${_src}"
    "#include <cmath>\n#include <type_traits>\n"
    "static_assert(std::is_same<decltype(std::abs(-1.5f)), float>::value, \"abs(float)\");\n"
    "static_assert(std::is_same<decltype(std::abs(-1.5)), double>::value, \"abs(double)\");\n")
  separate_arguments(_flags NATIVE_COMMAND "${CMAKE_CXX_FLAGS_INIT}")
  execute_process(COMMAND "${CMAKE_CXX_COMPILER}" ${_flags} -std=c++20 -fsyntax-only "${_src}"
                  RESULT_VARIABLE _rc OUTPUT_VARIABLE _out ERROR_VARIABLE _out)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "orbsdk-runtimes: std::abs does not bind to the floating-point overloads "
                        "with orbsdk's libc++:\n${_out}")
  endif()
endif()

message(STATUS "orbsdk-runtimes: ${ORBSDK_ABI} ABI, runtimes from ${ORBSDK_PREFIX}")

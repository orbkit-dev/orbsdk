#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# ORBSDK_TARGET keeps the two consoles apart: paths, macros, portlib stamps and refusals. ORB-96,
# decision-29, decision-30. That the PS4 output does not change is tests/sdk/check.sh's to show.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
unset ORBSDK_TARGET ORBSDK_PORTLIBS
RC=0
die() { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()  { printf 'ok       %s\n' "$*"; }
get() { ORBSDK_TARGET="$1" bash -c ". '${ROOT}/scripts/env.sh' && printf '%s' \"\${$2}\""; }
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

# 1. An unset target is the PS4, and nothing that is built is at the same path for both.
[[ $(get "" ORBSDK_SYSROOT) == "$(get orbis ORBSDK_SYSROOT)" ]] || die "an unset target is not orbis"
for v in ORBSDK_BUILD ORBSDK_WORK ORBSDK_PREFIX ORBSDK_SYSROOT ORBSDK_BIN ORBSDK_PORTLIBS ORBSDK_MESA_BUILD; do
  a="$(get orbis "${v}")"; b="$(get prospero "${v}")"
  [[ -n ${a} && -n ${b} && ${a} != "${b}" ]] || die "${v} is '${a}' for orbis and '${b}' for prospero"
done
w="$(get prospero ORBSDK_WORK)"
[[ $(ORBSDK_WORK="${w}" get prospero ORBSDK_WORK) == "${w}" ]] || die "a child that inherits ORBSDK_WORK gets another one"
(( RC )) || ok "the targets share no build path"

# 2. Anything else is refused by name, by the shell and by CMake.
out="$(ORBSDK_TARGET=ps5 bash -c "set -e; . '${ROOT}/scripts/env.sh'; echo REACHED" 2>&1)" && die "the shell accepts ORBSDK_TARGET=ps5"
[[ ${out} == *"ORBSDK_TARGET=ps5 is not a target"* && ${out} != *REACHED* ]] || die "the shell's refusal says: ${out}"
printf 'cmake_minimum_required(VERSION 3.16)\nproject(p C)\nadd_library(p STATIC p.c)\nif(PROJ)\norbis_create_eboot(p)\nendif()\n' > "${W}/CMakeLists.txt"
printf 'int p;\n' > "${W}/p.c"
conf() { rm -rf "${W}/b"; cmake -G Ninja -S "${W}" -B "${W}/b" -DCMAKE_TOOLCHAIN_FILE="${ROOT}/cmake/orbsdk.cmake" "$@" > "${W}/log" 2>&1; }
conf -DORBSDK_TARGET=ps5 && die "CMake accepts ORBSDK_TARGET=ps5"
grep -q "ORBSDK_TARGET is 'ps5'" "${W}/log" || die "CMake's refusal does not name the target"
(( RC )) || ok "an unknown target is refused"

# 3. The macros, from each driver that is built.
seen=0
for t in orbis prospero; do
  cc="$(get "${t}" ORBSDK_BIN)/${t}-clang"
  if [[ ! -x ${cc} ]]; then printf 'note     no %s-clang; run ORBSDK_TARGET=%s scripts/build-sysroot.sh\n' "${t}" "${t}"; continue; fi
  seen=$((seen+1))
  got="$("${cc}" -dM -E "${W}/p.c" | awk '$2 ~ /^(__ORBSDK__|__PROSPERO__|__ORBIS__|ORBIS|__PS4__|PS4)$/{print $2}' | LC_ALL=C sort | tr '\n' ' ')"
  want="__ORBSDK__ __PROSPERO__ "; [[ ${t} == orbis ]] && want="ORBIS PS4 __ORBIS__ __ORBSDK__ __PS4__ "
  [[ ${got} == "${want}" ]] || die "${t}-clang defines '${got}', not '${want}'"
done
(( seen == 2 )) || { (( RC )) && exit 1; printf 'INCOMPLETE  both sysroots are needed for the rest\n' >&2; exit 4; }
(( RC )) || ok "each driver defines its own target's macros and __ORBSDK__"

# 4. A portlib of the other target stops the configure, whichever way round.
for t in orbis prospero; do
  other=prospero; [[ ${t} == prospero ]] && other=orbis
  P="${W}/${t}/share/orbsdk/portlibs"; mkdir -p "${P}"
  abi="$(cat "$(get "${t}" ORBSDK_SYSROOT)/.orbsdk-abi")"
  printf '%s\ntarget: %s\n' "${abi}" "${t}" > "${P}/probe.abi"
  conf -DORBSDK_TARGET="${t}" -DORBSDK_PORTLIBS="${W}/${t}" || die "${t} refuses its own portlib: $(grep -m1 -A2 'CMake Error' "${W}/log")"
  # The same ABI on purpose, so that only the target can be the reason.
  printf '%s\ntarget: %s\n' "${abi}" "${other}" > "${P}/probe.abi"
  conf -DORBSDK_TARGET="${t}" -DORBSDK_PORTLIBS="${W}/${t}" && die "${t} accepts a portlib built for ${other}"
  grep -q "built for another target than ${t}" "${W}/log" || die "${t} fails for another reason than the target"
done
(( RC )) || ok "a portlib built for the other target stops the configure"

# 5. A build directory keeps its target, and an eboot is written by the target's own driver.
conf -DORBSDK_TARGET=prospero && ORBSDK_TARGET=orbis cmake "${W}/b" > "${W}/log" 2>&1 && cmake --build "${W}/b" > "${W}/log" 2>&1 \
  || die "a prospero library does not build: $(tail -3 "${W}/log")"
grep -q '^ORBSDK_TARGET:STRING=prospero$' "${W}/b/CMakeCache.txt" || die "the environment changed a configured directory's target"
for t in orbis prospero; do
  conf -DORBSDK_TARGET="${t}" -DPROJ=1 || die "orbis_create_eboot does not configure for ${t}"
  grep -q "/bin/${t}-elf build " "${W}/b/build.ninja" || die "an eboot for ${t} is not written by ${t}-elf"
  ! grep -qe '--paid' "${W}/b/build.ninja" || die "CMake passes an authority id, which is ${t}-elf's to choose"
done
(( RC )) || ok "a configured directory keeps its target, and each target has its own image writer"

# 6. Every header of orbsdk is in both sysroots, and a library there defines what it declares.
for t in orbis prospero; do
  python3 "${ROOT}/tests/target/headers.py" "$(get "${t}" ORBSDK_SYSROOT)" "$(get "${t}" ORBSDK_BIN)/${t}-clang++" "$(get "${t}" ORBSDK_LLVM_BIN)/llvm-nm" \
    "${ROOT}"/runtime/liborbis/include/*.h "${ROOT}"/sysroot/headers/*.h || die "${t}'s headers and libraries do not agree"
done
(( RC )) || ok "both sysroots have orbsdk's headers, and the libraries define what they declare"

(( RC == 0 )) && printf 'PASS    targets\n'
exit "${RC}"

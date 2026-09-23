#!/usr/bin/env bash
# The portlibs prefix matches its recipes, a stale ABI stamp stops a consumer's configure, and the
# sysroot answers for nothing the prefix provides. decision-17, decision-26, ORB-46, ORB-74.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
[[ -d ${ORBSDK_PORTLIBS} ]] || incomplete "no portlibs; run tools/orbis-portlib.sh build --all"

# 1. The real prefix.
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check --all >/dev/null || die "tools/orbis-portlib.sh check --all"
printf 'ok       %s matches every recipe\n' "${ORBSDK_PORTLIBS}"

# 2. A prefix holding one stamp: the configure passes with this sysroot's ABI and fails with another.
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
mkdir -p "${W}/prefix/share/orbsdk/portlibs" "${W}/src"
printf 'cmake_minimum_required(VERSION 3.16)\nproject(stamp_probe C)\n' > "${W}/src/CMakeLists.txt"
probe() { rm -rf "${W}/b"; cmake -S "${W}/src" -B "${W}/b" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_ROOT}/cmake/orbsdk.cmake" -DORBSDK_PORTLIBS="${W}/prefix" >"${W}/log" 2>&1; }
cp "${ORBSDK_SYSROOT}/.orbsdk-abi" "${W}/prefix/share/orbsdk/portlibs/probe.abi"
probe || { tail -5 "${W}/log" >&2; die "a portlib with this sysroot's ABI stops the configure"; }
printf '0000000000000000\n' > "${W}/prefix/share/orbsdk/portlibs/probe.abi"
if probe; then die "a portlib stamped with another ABI does not stop the configure"; fi
grep -q 'portlibs built on another sysroot ABI' "${W}/log" || die "the configure failed, but not on the stamp: $(grep -m1 'CMake Error' "${W}/log")"
printf 'ok       a stale stamp stops the configure, and a current one does not\n'

# 3. The shadow check, with a planted collision as the negative control. Section 1 is the positive
# half — the real prefix shares no path with the sysroot — and on its own it proves nothing, because a
# check that never fires looks the same as one that cannot. So: a scratch prefix holding two files the
# sysroot certainly also has, one a header by path and one an archive by its -l name. Both must be
# named. ORB-74, decision-26.
mkdir -p "${W}/shadow/include" "${W}/shadow/lib"
: > "${W}/shadow/include/stdio.h"
: > "${W}/shadow/lib/libc.a"
[[ -e ${ORBSDK_SYSROOT}/usr/include/stdio.h && -e ${ORBSDK_SYSROOT}/usr/lib/libc.a ]] \
  || die "the control needs usr/include/stdio.h and usr/lib/libc.a in the sysroot"
ORBSDK_PORTLIBS="${W}/shadow" "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check --all >"${W}/shadow.log" 2>&1 || true
grep -q 'the sysroot answers include/stdio.h first' "${W}/shadow.log" \
  || die "a header the sysroot also has was not reported: $(tail -3 "${W}/shadow.log" | tr '\n' ' ')"
grep -q -- '-lc resolves in the sysroot too' "${W}/shadow.log" \
  || die "an archive whose -l name the sysroot also answers was not reported"
printf 'ok       a path the sysroot also answers fails the check, and the real prefix has none\n'

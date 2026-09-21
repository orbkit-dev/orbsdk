#!/usr/bin/env bash
# The portlibs prefix matches its recipes, and a stale ABI stamp stops a consumer's configure.
# decision-17, ORB-46.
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

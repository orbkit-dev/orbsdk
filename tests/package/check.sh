#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# What orbis_create_pkg puts into a package: every file it must have, the program's own extra files, and the new
# content of an extra file after a change. The PlayStation 4 only; the other console has no packages (doc-29).
#
#   tests/package/check.sh        0 ok · 1 failed · 4 incomplete
set -euo pipefail
export ORBSDK_TARGET=orbis
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ -x ${ORBSDK_PKGTOOL} ]] || incomplete "no PkgTool.Core; run scripts/build-pkgtool.sh"

W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
mkdir "${W}/src"
printf 'int main(void) { return 0; }\n' > "${W}/src/main.c"
printf 'one\n' > "${W}/src/data.txt"
cat > "${W}/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.16)
project(package C)
add_executable(program main.c)
orbis_create_eboot(program)
orbis_create_pkg(program TITLE_ID ORBS00099 TITLE "Package check"
  EXTRA_FILES "${CMAKE_CURRENT_SOURCE_DIR}/data.txt:assets/data.txt")
CMAKE
cmake -G Ninja -S "${W}/src" -B "${W}/b" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" > "${W}/log" 2>&1 \
  && cmake --build "${W}/b" >> "${W}/log" 2>&1 || { tail -5 "${W}/log" >&2; die "the program does not build"; }

expected="assets/data.txt eboot.bin sce_module/libSceFios2.prx sce_module/libc.prx sce_sys/icon0.png sce_sys/param.sfo "
staged="$(cd "${W}/b/pkg-stage/ORBS00099" && find . -type f ! -name '*.gp4' ! -name pkg-build.log | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
[[ ${staged} == "${expected}" ]] || die "the package has: ${staged}
        expected: ${expected}"
gp4="$(find "${W}/b" -name '*.gp4' | head -1)"
[[ -n ${gp4} ]] || die "no .gp4 to compare"
listed="$(grep -oE 'targ_path="[^"]+"' "${gp4}" | cut -d'"' -f2 | LC_ALL=C sort | tr '\n' ' ')"
[[ ${listed} == "${expected}" ]] || die "the .gp4 lists: ${listed}
        expected: ${expected}"
pkg="$(find "${W}/b" -name 'IV0000-ORBS00099_00-*.pkg' | head -1)"
[[ -s ${pkg} ]] || die "no package"
printf 'ok       a package has every file it needs and the program'"'"'s own\n'

before="$(cksum < "${pkg}")"
sleep 1; printf 'two\n' > "${W}/src/data.txt"
cmake --build "${W}/b" >> "${W}/log" 2>&1 || die "the second build failed"
[[ $(cat "${W}/b/pkg-stage/ORBS00099/assets/data.txt") == two && $(cksum < "${pkg}") != "${before}" ]] \
  || die "a changed extra file did not make a new package"
printf 'ok       a changed extra file makes a new package\n'

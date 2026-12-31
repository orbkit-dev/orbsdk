#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# What orbis_create_app makes for the console of ORBSDK_TARGET: every file it must have, the program's own files, the
# new content of one after a change, and a refusal of a wrong argument.
#
#   tests/package/check.sh        0 ok · 1 failed · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ ${ORBSDK_TARGET} != orbis || -x ${ORBSDK_PKGTOOL} ]] || incomplete "no PkgTool.Core; run scripts/build-pkgtool.sh"

W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
mkdir "${W}/src"
printf 'int main(void) { return 0; }\n' > "${W}/src/main.c"
printf 'one\n' > "${W}/src/data.txt"
mkdir -p "${W}/src/levels/first"; printf 'a\n' > "${W}/src/levels/first/a level.txt"
cat > "${W}/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.16)
project(package C)
add_executable(program main.c)
if(NOT ID)
  set(ID ORBS00099)
endif()
orbis_create_app(program TITLE_ID ${ID} TITLE "Package \"check\" ąę" VERSION 01.02 DATA levels
  EXTRA_FILES "${CMAKE_CURRENT_SOURCE_DIR}/data.txt:assets/data.txt")
CMAKE
cmake -G Ninja -S "${W}/src" -B "${W}/b" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" > "${W}/log" 2>&1 \
  && cmake --build "${W}/b" >> "${W}/log" 2>&1 || { tail -5 "${W}/log" >&2; die "the program does not build"; }

APP="${W}/b/pkg-stage/ORBS00099"
expected="assets/data.txt eboot.bin levels/first/a level.txt sce_module/libSceFios2.prx sce_module/libc.prx sce_sys/icon0.png sce_sys/param.sfo "
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  APP="${W}/b/ORBS00099"
  expected="assets/data.txt eboot.bin levels/first/a level.txt sce_module/libc.prx sce_sys/icon0.png sce_sys/param.json "
fi
staged="$(cd "${APP}" && find . -type f ! -name '*.gp4' ! -name pkg-build.log | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
[[ ${staged} == "${expected}" ]] || die "the package has: ${staged}
        expected: ${expected}"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  python3 - "${APP}/sce_sys/param.json" <<'PY' || die "param.json does not describe the program"
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["titleId"] == "ORBS00099" and d["contentId"] == "IV0000-ORBS00099_00-ORBS000990000000", d
assert d["contentVersion"] == "01.002.000" and d["masterVersion"] == "01.02", d
assert d["localizedParameters"]["en-US"]["titleName"] == 'Package "check" ąę', d
PY
  pkg="${APP}/assets/data.txt"
else
gp4="$(find "${W}/b" -name '*.gp4' | head -1)"
[[ -n ${gp4} ]] || die "no .gp4 to compare"
listed="$(grep -oE 'targ_path="[^"]+"' "${gp4}" | cut -d'"' -f2 | LC_ALL=C sort | tr '\n' ' ')"
[[ ${listed} == "${expected}" ]] || die "the .gp4 lists: ${listed}
        expected: ${expected}"
pkg="$(find "${W}/b" -name 'IV0000-ORBS00099_00-*.pkg' | head -1)"
[[ -s ${pkg} ]] || die "no package"
fi
printf 'ok       a program for the console has every file it needs and the program'"'"'s own\n'

before="$(cksum < "${pkg}")"
sleep 1; printf 'two\n' > "${W}/src/data.txt"
cmake --build "${W}/b" >> "${W}/log" 2>&1 || die "the second build failed"
[[ $(cat "${APP}/assets/data.txt") == two && $(cksum < "${pkg}") != "${before}" ]] \
  || die "a changed extra file did not make a new package"
printf 'ok       a changed file of the program is in the new build\n'

printf 'b\n' > "${W}/src/levels/second.txt"; rm "${W}/src/levels/first/a level.txt"
cmake --build "${W}/b" >> "${W}/log" 2>&1 || die "the third build failed"
[[ -f ${APP}/levels/second.txt && ! -e "${APP}/levels/first/a level.txt" ]] || die "a new or a deleted file of DATA is not followed"
printf 'ok       a new and a deleted file of a data directory are followed\n'

cmake -DID=ps5game "${W}/b" >> "${W}/log" 2>&1 && die "TITLE_ID ps5game is accepted"
# CMake breaks the message into lines.
tr -s ' \n' ' ' < "${W}/log" | grep -q "TITLE_ID must be four capital letters and five digits, not 'ps5game'" || die "the refusal does not name the title id"
printf 'ok       a wrong title id stops the configure\n'

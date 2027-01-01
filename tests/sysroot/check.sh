#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# <cmath> and <math.h> of the sysroot agree, in either order. tests/orbabi checks the declarations of Sony's API.
#
# Exit codes: 0 ok · 1 failed · 4 incomplete
set -uo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
RC=0
die()  { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ -x ${ORBSDK_BIN}/orbis-clang ]]         || incomplete "no orbis-clang; run scripts/build-sdk.sh"
# std::abs of a float is the float function, whichever of <math.h> and <cmath> comes first.
for order in '<math.h> <cmath>' '<cmath> <math.h>'; do
  printf '#include %s\n#include %s\n#include <type_traits>\nstatic_assert(std::is_same<decltype(std::abs(-1.5f)), float>::value, "an integer function");\n' ${order} |
    "${ORBSDK_BIN}/orbis-clang++" -x c++ -std=c++17 -fsyntax-only - || die "std::abs(float) is not the float function after ${order}"
done

(( RC == 0 )) && printf 'PASS    sysroot\n'
exit "${RC}"

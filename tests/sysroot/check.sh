#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The PlayStation 4's sysroot has exactly the headers of sysroot/orbis-headers.txt, and each of them compiles.
#
# Exit codes: 0 ok · 1 failed · 4 incomplete
set -uo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
RC=0
die()  { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()   { printf 'ok       %s\n' "$*"; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"
[[ -x ${ORBSDK_BIN}/orbis-clang ]]         || incomplete "no orbis-clang; run scripts/build-sdk.sh"
MANIFEST="${ORBSDK_ROOT}/sysroot/orbis-headers.txt"
[[ -r ${MANIFEST} ]] || incomplete "no sysroot/orbis-headers.txt"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

LISTED=(); while IFS= read -r line; do LISTED+=("${line}"); done < <(awk '!/^ *(#|$)/{print $1}' "${MANIFEST}")
(( ${#LISTED[@]} )) || die "the manifest lists nothing"

# 1. Every listed header is in the sysroot, and nothing else is.
for h in "${LISTED[@]}"; do
  [[ -f ${ORBSDK_SYSROOT}/usr/include/${h} ]] || die "${h} is listed and not in the sysroot"
done
PRESENT=(); while IFS= read -r line; do PRESENT+=("${line}"); done < <(cd "${ORBSDK_SYSROOT}/usr/include" && find orbis -name '*.h' | LC_ALL=C sort)
extra=""
listed="$(printf '%s\n' "${LISTED[@]}")"  # not a pipe: grep -q closes it early, and pipefail reads that as no match
for h in "${PRESENT[@]}"; do
  grep -qxF "${h}" <<< "${listed}" || extra+=" ${h}"
done
[[ -z ${extra} ]] || die "in the sysroot and listed by nothing:${extra}"
(( RC )) || ok "the sysroot holds exactly the ${#LISTED[@]} headers the manifest lists"

# 2. Each one compiles, as C and as C++. Some of OpenOrbis's use types that they do not include.
PRELUDE='#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>'
for h in "${LISTED[@]}"; do
  for lang in c cpp; do
    cc="${ORBSDK_BIN}/orbis-clang"; [[ ${lang} == cpp ]] && cc="${ORBSDK_BIN}/orbis-clang++"
    printf '%s\n#include <%s>\n' "${PRELUDE}" "${h}" > "${W}/pre.${lang}"
    "${cc}" -fsyntax-only "${W}/pre.${lang}" >"${W}/pre.log" 2>&1 \
      || die "<${h}> does not compile as ${lang}: $(grep -m1 'error:' "${W}/pre.log")"
  done
done
(( RC )) || ok "every listed header compiles, as C and as C++"

# std::abs of a float is the float function, whichever of <math.h> and <cmath> comes first.
for order in '<math.h> <cmath>' '<cmath> <math.h>'; do
  printf '#include %s\n#include %s\n#include <type_traits>\nstatic_assert(std::is_same<decltype(std::abs(-1.5f)), float>::value, "an integer function");\n' ${order} |
    "${ORBSDK_BIN}/orbis-clang++" -x c++ -std=c++17 -fsyntax-only - || die "std::abs(float) is not the float function after ${order}"
done

(( RC == 0 )) && printf 'PASS    sysroot orbis headers\n'
exit "${RC}"

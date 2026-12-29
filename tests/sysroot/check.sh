#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The sysroot stages exactly the orbis headers sysroot/orbis-headers.txt lists, every one of them
# compiles, and everything that includes one finds it. ORB-92, and the surface ORB-79.2 replaces.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -uo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
RC=0
die()  { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()   { printf 'ok       %s\n' "$*"; }
note() { printf 'note     %s\n' "$*"; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
[[ -x ${ORBSDK_BIN}/orbis-clang ]]         || incomplete "no orbis-clang; run scripts/build-sysroot.sh"
MANIFEST="${ORBSDK_ROOT}/sysroot/orbis-headers.txt"
[[ -r ${MANIFEST} ]] || incomplete "no sysroot/orbis-headers.txt"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

mapfile -t LISTED < <(grep -vE '^\s*(#|$)' "${MANIFEST}")
(( ${#LISTED[@]} )) || die "the manifest lists nothing"

# 1. Every listed header is in the sysroot, and nothing unlisted is.
#
# ⚠ THE SECOND HALF IS THE POINT. Before ORB-92 the build did `cp -R orbis`, so a list would have been
# satisfied by a tree containing everything. The check that the sysroot holds NO orbis header the
# manifest does not name is what makes the manifest a decision rather than a description.
for h in "${LISTED[@]}"; do
  [[ -f ${ORBSDK_SYSROOT}/usr/include/${h} ]] || die "${h} is listed and not in the sysroot"
done
mapfile -t PRESENT < <(cd "${ORBSDK_SYSROOT}/usr/include" && find orbis -name '*.h' | LC_ALL=C sort)
extra=""
listed="$(printf '%s\n' "${LISTED[@]}")"  # not a pipe: grep -q closes it early, and pipefail reads that as no match
for h in "${PRESENT[@]}"; do
  grep -qxF "${h}" <<< "${listed}" || extra+=" ${h}"
done
[[ -z ${extra} ]] || die "in the sysroot and listed by nothing:${extra}"
(( RC )) || ok "the sysroot holds exactly the ${#LISTED[@]} headers the manifest lists"

# 2. Each one compiles on its own, as C and as C++.
#
# ⚠ A MANIFEST COMPUTED BY READING #include LINES IS A HYPOTHESIS. Writing this list the first time
# missed that orbis/_types/ime_dialog.h reaches its neighbour with `#include "rtc.h"` — a quoted
# include, which resolves against the including file's directory, so the walker picked orbis/rtc.h and
# the build died on `'rtc.h' file not found`. Only a compile finds that class of mistake, and it finds
# it for every header rather than for the one somebody happened to use.
# ⚠ AND THEY ARE NOT SELF-CONTAINED, which is the predecessor's defect and not this change's. Six of
# the 28 use size_t, int32_t, uint64_t or bool without including the header that defines them, so they
# compile only after something else has. Three of those six are SEED headers — CommonDialog.h,
# Keyboard.h and Net.h — so a bare C file that includes one of them fails today, before and after
# ORB-92. The prelude below is what every real consumer already has, and the headers that need it are
# listed rather than asserted away: a generated replacement (ORB-79.2) must not repeat this.
PRELUDE='#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>'
needs_prelude=""
for h in "${LISTED[@]}"; do
  for lang in c cpp; do
    cc="${ORBSDK_BIN}/orbis-clang"; [[ ${lang} == cpp ]] && cc="${ORBSDK_BIN}/orbis-clang++"
    printf '#include <%s>\n' "${h}" > "${W}/bare.${lang}"
    if "${cc}" -fsyntax-only "${W}/bare.${lang}" >"${W}/bare.log" 2>&1; then continue; fi
    printf '%s\n#include <%s>\n' "${PRELUDE}" "${h}" > "${W}/pre.${lang}"
    if "${cc}" -fsyntax-only "${W}/pre.${lang}" >"${W}/pre.log" 2>&1; then
      needs_prelude+=" ${h}(${lang})"
    else
      die "<${h}> does not compile as ${lang} even with stddef/stdint/stdbool: $(grep -m1 'error:' "${W}/pre.log")"
    fi
  done
done
(( RC )) || ok "every listed header compiles, as C and as C++"
[[ -z ${needs_prelude} ]] || note "not self-contained, needs stddef/stdint/stdbool first:${needs_prelude}"

# 3. Everything that includes an orbis header finds it — this tree and every fork on its orbsdk branch.
#
# ⚠ This is the half a manifest cannot get right by reasoning: the set is whatever the consumers ask
# for, and the consumers are five repositories that change without this one. A fork that is not checked
# out is skipped with a note rather than passing silently.
# ⚠ build/ IS EXCLUDED, and leaving it in cost a false finding: build/dist holds an UNPACKED archive
# whose own sysroot/usr/include/orbis/*.h include eight _types headers nothing in any source tree wants.
# Scanning a build output asks what a previous build contained, not what the sources need.
scan() { grep -rhoE '#include <orbis/[A-Za-z0-9_/]+\.h>' "$1" \
           --include='*.c' --include='*.cpp' --include='*.h' --include='*.hpp' \
           --exclude-dir=build --exclude-dir=.git --exclude-dir=dist 2>/dev/null \
         | sed 's/.*<//; s/>//' | LC_ALL=C sort -u; }
want="${W}/want"; : > "${want}"
scan "${ORBSDK_ROOT}" >> "${want}"
for d in RetroArch OpenGothic sonic3air mesa-ps4 SDL2; do
  p="${ORBSDK_PORTS}/${d}"
  if [[ ! -d ${p} ]]; then note "${d} is not checked out; its includes were not scanned"; continue; fi
  br="$(git -C "${p}" branch --show-current 2>/dev/null || true)"
  [[ ${br} == orbsdk ]] || note "${d} is on '${br}', not orbsdk; scanned anyway"
  scan "${p}" >> "${want}"
done
LC_ALL=C sort -u -o "${want}" "${want}"
n=0; miss=""
while read -r h; do
  [[ -n ${h} ]] || continue; n=$((n+1))
  [[ -f ${ORBSDK_SYSROOT}/usr/include/${h} ]] || miss+=" ${h}"
done < "${want}"
[[ -z ${miss} ]] || die "included by something and not in the sysroot:${miss}"
(( RC )) || ok "all ${n} orbis headers anything includes resolve in the sysroot"

# 4. How far the replacement still has to go, printed rather than asserted (ORB-79.2).
avail="$(find "${ORBSDK_SDK}/include/orbis" -name '*.h' 2>/dev/null | wc -l | tr -d ' ')"
printf 'note     %s of the predecessor'\''s %s orbis headers remain; %s are included by name\n' \
  "${#LISTED[@]}" "${avail:-?}" "${n}"

(( RC == 0 )) && printf 'PASS    sysroot orbis headers\n'
exit "${RC}"

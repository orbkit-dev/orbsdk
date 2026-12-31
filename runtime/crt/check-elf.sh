#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Check a linked image against orbsdk's crt contract (ORB-36). Host only, no console.
#
#   usage: runtime/crt/check-elf.sh exe|module <image.elf>
#
# exe:    e_entry is _start; .data.sce_process_param is 0x50 bytes (0x60 on the PlayStation 5, with the
#         SDK version at +0x14), "ORBI", page-aligned on the PlayStation 4; exactly
#         one function in the image loads the address of .init_array (the crt's __orbsdk_start).
# module: .data.sce_module_param is 0x18 bytes (0x20) with its magic, page-aligned likewise; DT_INIT is _init and
#         DT_FINI is _fini; __orbsdk_module_init is there; exactly one function walks .init_array.
# Exit codes: 0 ok · 1 failed · 2 usage
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
KIND="${1:-}"; ELF="${2:-}"
[[ ${KIND} == exe || ${KIND} == module ]] && [[ -f ${ELF} ]] || { sed -n '5,13p' "$0" >&2; exit 2; }
R="${ORBSDK_LLVM_BIN}/llvm-readelf"
fail() { printf 'FAILED  %s: %s\n' "$(basename "${ELF}")" "$*" >&2; exit 1; }
sym() { "${R}" -s "${ELF}" | awk -v n="$1" '$8 == n && !f { print $2; f = 1 }'; }   # reads to the end: pipefail
hex() { printf '%d' "0x$1"; }

sec="$([[ ${KIND} == exe ]] && echo .data.sce_process_param || echo .data.sce_module_param)"
line="$("${R}" -S -W "${ELF}" | grep -F " ${sec} ")" || fail "no ${sec}"
read -r addr size <<<"$(awk '{ for (i = 1; i <= NF; i++) if ($i == "PROGBITS") { print $(i+1), $(i+3); exit } }' <<<"${line}")"
# What differs between the consoles: the parameter's size, and its first 16 bytes. On the PlayStation 5 it
# sits inside RELRO, where a page boundary means nothing.
PSIZE=50; PHEAD=50000000000000004f52424903000000; MSIZE=18; MHEAD=1800000000000000bff4133c01000000; ALIGNED=0x4000
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  PSIZE=60; PHEAD=60000000000000004f52424905000000; MSIZE=20; MHEAD=2000000000000000bff4133c03000000; ALIGNED=8
fi
(( $(hex "${addr}") % ALIGNED == 0 )) || fail "${sec} at 0x${addr} is not on a 16 KiB page"
bytes="$("${R}" -x "${sec}" "${ELF}" | awk '/^0x/ { for (i = 2; i <= 5; i++) printf "%s", $i }')"
if [[ ${KIND} == exe ]]; then
  (( $(hex "${size}") == $(hex "${PSIZE}") )) || fail "${sec} is 0x${size} bytes, want 0x${PSIZE}"
  [[ ${bytes:0:32} == "${PHEAD}" ]] || fail "${sec} starts with ${bytes:0:32}, want ${PHEAD}"
  entry="$("${R}" -h "${ELF}" | awk '/Entry point/ { print $4 }')"
  start="$(sym _start)"
  [[ -n ${start} ]] && (( entry == $(hex "${start}") )) || fail "e_entry ${entry} is not _start (0x${start})"
  printf 'ok       %s: e_entry %s = _start; %s at 0x%s, 0x%s bytes, ORBI\n' "$(basename "${ELF}")" "${entry}" "${sec}" "${addr}" "${PSIZE}"
else
  (( $(hex "${size}") == $(hex "${MSIZE}") )) || fail "${sec} is 0x${size} bytes, want 0x${MSIZE}"
  [[ ${bytes:0:32} == "${MHEAD}" ]] || fail "${sec} starts with ${bytes:0:32}, want ${MHEAD}"
  dyn="$("${R}" -d "${ELF}")"
  init="$(awk '/\(INIT\)/ { print $3 }' <<<"${dyn}")"; fini="$(awk '/\(FINI\)/ { print $3 }' <<<"${dyn}")"
  [[ -n ${init} ]] && (( init == $(hex "$(sym _init)") )) || fail "DT_INIT ${init:-missing} is not _init"
  [[ -n ${fini} ]] && (( fini == $(hex "$(sym _fini)") )) || fail "DT_FINI ${fini:-missing} is not _fini"
  # The loader does not look it up, so a library whose version script hides it is a working module (doc-19).
  init="$("${R}" -s "${ELF}" | awk '$8 == "__orbsdk_module_init" { b = ($5 == "GLOBAL" && $6 == "DEFAULT") ? "exported" : "hidden" } END { print b }')"
  [[ -n ${init} ]] || fail "no __orbsdk_module_init"
  printf 'ok       %s: %s at 0x%s, 0x%s bytes; DT_INIT = _init, DT_FINI = _fini; __orbsdk_module_init %s\n' \
    "$(basename "${ELF}")" "${sec}" "${addr}" "${MSIZE}" "${init}"
fi

# One walker: the functions whose code takes the address of .init_array's start.
ia="$("${R}" -S -W "${ELF}" | awk '$2 == ".init_array" { print $4 }')"
if [[ -n ${ia} ]]; then
  ia="0x$(sed 's/^0*//' <<<"${ia}")"
  walkers="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -d --no-show-raw-insn "${ELF}" \
    | awk -v a="# ${ia}" '/^[0-9a-f]+ <.*>:$/ { fn = $2 } index($0, a) && ($0 ~ /lea|mov/) { print fn }' | sort -u)"
  n="$(grep -c . <<<"${walkers}" || true)"
  [[ ${n} == 1 ]] || fail ".init_array has ${n} walkers: $(tr '\n' ' ' <<<"${walkers}")"
  printf "ok       %s: .init_array at %s, one walker %s\n" "$(basename "${ELF}")" "${ia}" "${walkers%:}"
fi

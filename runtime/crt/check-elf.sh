#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Check a linked image against orbsdk's crt contract (ORB-36). Host only, no console.
#
#   usage: runtime/crt/check-elf.sh exe|module <image.elf>
#
# exe:    e_entry is _start; .data.sce_process_param is 0x50 bytes, "ORBI", page-aligned; exactly
#         one function in the image loads the address of .init_array (the crt's __orbsdk_start).
# module: .data.sce_module_param is 0x18 bytes with its magic, page-aligned; DT_INIT is _init and
#         DT_FINI is _fini; __orbsdk_module_init is a global; exactly one function walks .init_array.
# Exit codes: 0 ok · 1 failed · 2 usage
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
KIND="${1:-}"; ELF="${2:-}"
[[ ${KIND} == exe || ${KIND} == module ]] && [[ -f ${ELF} ]] || { sed -n '5,12p' "$0" >&2; exit 2; }
R="${ORBSDK_LLVM_BIN}/llvm-readelf"
fail() { printf 'FAILED  %s: %s\n' "$(basename "${ELF}")" "$*" >&2; exit 1; }
sym() { "${R}" -s "${ELF}" | awk -v n="$1" '$8 == n { print $2; exit }'; }
hex() { printf '%d' "0x$1"; }

sec="$([[ ${KIND} == exe ]] && echo .data.sce_process_param || echo .data.sce_module_param)"
line="$("${R}" -S -W "${ELF}" | grep -F " ${sec} ")" || fail "no ${sec}"
read -r addr size <<<"$(awk '{ for (i = 1; i <= NF; i++) if ($i == "PROGBITS") { print $(i+1), $(i+3); exit } }' <<<"${line}")"
(( $(hex "${addr}") % 0x4000 == 0 )) || fail "${sec} at 0x${addr} is not on a 16 KiB page"
bytes="$("${R}" -x "${sec}" "${ELF}" | awk '/^0x/ { for (i = 2; i <= 5; i++) printf "%s", $i }')"
if [[ ${KIND} == exe ]]; then
  [[ $(hex "${size}") == 80 ]] || fail "${sec} is 0x${size} bytes, want 0x50"
  [[ ${bytes:0:32} == 50000000000000004f52424903000000 ]] || fail "${sec} does not start with size 0x50, ORBI, 3"
  entry="$("${R}" -h "${ELF}" | awk '/Entry point/ { print $4 }')"
  start="$(sym _start)"
  [[ -n ${start} ]] && (( entry == $(hex "${start}") )) || fail "e_entry ${entry} is not _start (0x${start})"
  printf 'ok       %s: e_entry %s = _start; %s at 0x%s, 0x50 bytes, ORBI\n' "$(basename "${ELF}")" "${entry}" "${sec}" "${addr}"
else
  [[ $(hex "${size}") == 24 ]] || fail "${sec} is 0x${size} bytes, want 0x18"
  [[ ${bytes:0:32} == 1800000000000000bff4133c01000000 ]] || fail "${sec} does not start with size 0x18, magic 0x3c13f4bf, 1"
  dyn="$("${R}" -d "${ELF}")"
  init="$(awk '/\(INIT\)/ { print $3 }' <<<"${dyn}")"; fini="$(awk '/\(FINI\)/ { print $3 }' <<<"${dyn}")"
  [[ -n ${init} ]] && (( init == $(hex "$(sym _init)") )) || fail "DT_INIT ${init:-missing} is not _init"
  [[ -n ${fini} ]] && (( fini == $(hex "$(sym _fini)") )) || fail "DT_FINI ${fini:-missing} is not _fini"
  "${R}" -s "${ELF}" | awk '$8 == "__orbsdk_module_init" && $5 == "GLOBAL" && $6 == "DEFAULT" { f = 1 } END { exit !f }' \
    || fail "__orbsdk_module_init is not a default-visibility global"
  printf 'ok       %s: %s at 0x%s, 0x18 bytes; DT_INIT = _init, DT_FINI = _fini; __orbsdk_module_init exported\n' \
    "$(basename "${ELF}")" "${sec}" "${addr}"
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

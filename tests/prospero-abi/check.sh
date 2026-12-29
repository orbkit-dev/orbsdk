#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# abi/prospero_abi.h against the PlayStation 5's sysroot, and each of its numbers changed once: every change has to
# fail the compile, on that number's own assertion. No console needed. doc-34.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
export ORBSDK_TARGET
[[ -x ${ORBSDK_BIN}/prospero-clang && -d ${ORBSDK_SYSROOT}/usr/include ]] \
  || { printf 'INCOMPLETE  no PS5 sysroot; run ORBSDK_TARGET=prospero scripts/build-sysroot.sh\n' >&2; exit 4; }
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
H="${ORBSDK_ROOT}/abi/prospero_abi.h"
compile() { "${ORBSDK_BIN}/prospero-clang" -std=c11 -fsyntax-only -DPROSPERO_ABI_CHECK_HEADERS -x c "$1"; }

compile "${H}" || { printf 'FAILED   the sysroot is not what the console uses\n' >&2; exit 1; }
printf 'ok       the sysroot has what was measured on the console\n'

control() { # <name>
  sed -E "s/^(  $1 = )([^,]*),/\1(\2) + 1,/" "${H}" > "${W}/$1.h"
  if cmp -s "${H}" "${W}/$1.h"; then printf 'FAILED   %s was not changed\n' "$1"
  elif compile "${W}/$1.h" 2> "${W}/$1.log"; then printf 'FAILED   %s: nothing asserts it\n' "$1"
  elif ! grep -qE "static assertion failed.*$1( |\"|$|:)" "${W}/$1.log"; then printf 'FAILED   %s fails for another reason\n' "$1"; fi
}
export -f control compile; export H W ORBSDK_BIN
names="$(sed -nE 's/^  (PROSPERO_ABI_[A-Z0-9_]+) = .*/\1/p' "${H}")"
bad="$(xargs -P 8 -n 1 bash -c 'control "$0"' <<< "${names}")"
[[ -z ${bad} ]] || { printf '%s\n' "${bad}" >&2; exit 1; }
printf 'ok       each of the %s numbers fails the compile when it is changed\n' "$(wc -l <<< "${names}" | tr -d ' ')"
printf 'PASS    prospero-abi\n'

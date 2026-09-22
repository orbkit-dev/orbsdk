#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Refuse a libc archive that bypasses libkernel. ORB-56, doc-21.
#
#   usage: runtime/libc/check-archive.sh <libc.a>
#
# Fails (exit 1) if any member issues the syscall instruction, which on this console may only come
# from libkernel's text, or defines environ, __progname, errno or __error, which are libkernel's.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
A="${1:?usage: check-archive.sh <libc.a>}"

sc="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -d --no-show-raw-insn "${A}" \
      | awk '/^[^ \t].*:$/ {obj=$0} /^[ \t]+[0-9a-f]+:[ \t]+syscall/ {print obj}' | sort -u)"
[[ -z ${sc} ]] || { printf 'FAILED  %s issues the syscall instruction in: %s\n' "${A}" "${sc}" >&2; exit 1; }
own="$("${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${A}" 2>/dev/null \
       | awk 'NF==3 && $2 !~ /^[a-z]$/ && ($3=="environ" || $3=="__progname" || $3=="errno" || $3=="__error") {print $3}' | sort -u)"
[[ -z ${own} ]] || { printf 'FAILED  %s defines what libkernel owns: %s\n' "${A}" "${own}" >&2; exit 1; }

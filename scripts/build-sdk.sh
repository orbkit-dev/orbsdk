#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the whole sysroot for the console of ORBSDK_TARGET, from nothing or over an earlier build. It is a cycle,
# so build-sysroot.sh runs three times; doc-10 says why. This list is the only place that holds the order.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   scripts/build-sdk.sh
set -euo pipefail
[[ $# -eq 0 ]] || { sed -n '10p' "$0" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The last pass has everything it needs, so there a missing part is a failure.
for step in build-sysroot.sh build-libc.sh build-sysroot.sh build-runtimes.sh "build-sysroot.sh --final"; do
  printf '== %s\n' "${step}"
  rc=0; "${HERE}/"${step} || rc=$?
  (( rc == 0 )) || { printf 'stopped  scripts/%s returned %s\n' "${step}" "${rc}" >&2; exit "${rc}"; }
done

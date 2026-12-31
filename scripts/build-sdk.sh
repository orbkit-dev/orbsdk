#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the SDK for the console of ORBSDK_TARGET: the compiler driver and the sysroot with its headers and libraries.
#
#   scripts/build-sdk.sh [--from libc|runtimes]
#
#   --from   keep what the earlier steps made: "libc" after a change in runtime/libc, "runtimes" after a change in
#            runtime/libc-fixes or runtime/liborbis
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

# Each step puts its result in the sysroot, where the next one finds it. doc-10.
STEPS=(build-sysroot build-libc build-runtimes finish-sysroot)
case "${1:-}" in
  '') ;;
  --from)
    [[ $# -eq 2 ]] || { orbsdk_usage "$0" >&2; exit 2; }
    case "$2" in
      libc)     STEPS=(build-libc build-runtimes finish-sysroot) ;;
      runtimes) STEPS=(build-runtimes finish-sysroot) ;;
      *) orbsdk_usage "$0" >&2; exit 2 ;;
    esac ;;
  *) orbsdk_usage "$0" >&2; exit 2 ;;
esac

# A sysroot without this file is not complete, and nothing accepts it.
rm -f "${ORBSDK_SYSROOT:?}/.orbsdk-sysroot"
for step in "${STEPS[@]}"; do
  printf '== %s\n' "${step}"
  rc=0; bash "${ORBSDK_ROOT}/scripts/${step}.sh" || rc=$?
  (( rc == 0 )) || { printf 'stopped  scripts/%s.sh returned %s\n' "${step}" "${rc}" >&2; exit "${rc}"; }
done

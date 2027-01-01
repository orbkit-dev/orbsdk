#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Collect the licence texts that go into the package of a port: the program's own, and those of what it links. doc-53, doc-56.
#
#   scripts/port-licenses.sh <out-dir> <file of the program's licence> [<portlib>]...
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
[[ $# -ge 2 ]] || { sed -n '7p' "$0" >&2; exit 2; }
OUT="$1"; OWN="$2"; shift 2
[[ -s ${OWN} ]] || { printf 'FAILED  no licence text %s\n' "${OWN}" >&2; exit 1; }
DIRS=()
for d in FreeBSD LLVM orbsdk; do DIRS+=("${ORBSDK_SYSROOT}/usr/share/licenses/${d}"); done
for d in "$@"; do DIRS+=("${ORBSDK_PORTLIBS}/share/licenses/${d}"); done
for d in "${DIRS[@]}"; do [[ -d ${d} ]] || { printf 'FAILED  no licence texts in %s\n' "${d}" >&2; exit 1; }; done
rm -rf "${OUT:?}"; mkdir -p "${OUT}"
cp "${OWN}" "${OUT}/"
for d in "${DIRS[@]}"; do cp -R "${d}" "${OUT}/"; done

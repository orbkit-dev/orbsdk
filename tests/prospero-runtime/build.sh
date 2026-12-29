#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the runtime test for the console with prospero-clang++ and nothing but its defaults. ORB-ps5.2, doc-33.
# It has no package of its own: its eboot.bin replaces the one of tests/prospero-hello's title.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
export ORBSDK_TARGET
W="${ORBSDK_WORK}/orbsdk-runtime-test"; mkdir -p "${W}"
[[ -x ${ORBSDK_BIN}/prospero-clang++ && -f ${ORBSDK_SYSROOT}/usr/lib/liborbis.a ]] \
  || { printf 'INCOMPLETE  no PS5 runtime; run ORBSDK_TARGET=prospero scripts/build-runtimes.sh\n' >&2; exit 4; }
"${ORBSDK_BIN}/prospero-clang++" -std=c++20 -O2 -Wall -Wextra -Werror "${ORBSDK_ROOT}/tests/prospero-runtime/main.cpp" -o "${W}/runtime.elf"
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/runtime.elf"
"${ORBSDK_BIN}/prospero-elf" build "${W}/runtime.elf" --oelf "${W}/runtime.oelf" --eboot "${W}/eboot.bin"
printf 'ok       %s\n' "${W}/eboot.bin"

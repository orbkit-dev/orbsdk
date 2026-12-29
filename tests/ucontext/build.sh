#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build tests/ucontext for the console of ORBSDK_TARGET. The PlayStation 4 gets a package; on the PlayStation 5 its
# eboot.bin replaces the one of tests/prospero-hello's title. orb-misc.8, doc-34.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED   %s\n' "$*" >&2; exit 1; }
[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang++ && -f ${ORBSDK_SYSROOT}/usr/lib/liborbis.a ]] \
  || { printf 'INCOMPLETE  no runtime for %s; run scripts/build-runtimes.sh\n' "${ORBSDK_TARGET}" >&2; exit 4; }
W="${ORBSDK_WORK}/orbsdk-ucontext-test"; mkdir -p "${W}"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang++" -std=c++20 -O2 -mavx -Wall -Wextra -Werror "${ORBSDK_ROOT}/tests/ucontext/main.cpp" -o "${W}/ucontext.elf"
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/ucontext.elf"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-elf" build "${W}/ucontext.elf" --oelf "${W}/ucontext.oelf" --eboot "${W}/eboot.bin"
if [[ ${ORBSDK_TARGET} == orbis ]]; then
  "${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${W}/eboot.bin" --out-dir "${W}" --title-id ORBS00031 --title "orbsdk ucontext test" | grep '^pkg: ' \
    || die "make-pkg"
else printf 'ok       %s\n' "${W}/eboot.bin"; fi

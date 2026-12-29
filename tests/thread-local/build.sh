#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build tests/thread-local for the console of ORBSDK_TARGET: a package on the PlayStation 4, and on the PlayStation 5 an
# eboot.bin for the title of tests/prospero-hello. The result is in the console's log.
#
#   tests/thread-local/build.sh [title id [name of the build]]
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang++ && -f ${ORBSDK_SYSROOT}/usr/lib/liborbis.a ]] \
  || { printf 'INCOMPLETE  no runtime for %s; run scripts/build-sdk.sh\n' "${ORBSDK_TARGET}" >&2; exit 4; }
TITLE_ID="${1:-ORBS00041}"; NAME="${2:-fixed}"
W="${ORBSDK_WORK}/orbsdk-thread-local/${ORBSDK_TARGET}-${NAME}"; mkdir -p "${W}"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-clang++" -std=c++20 -O2 -Wall -Wextra -Werror -DTL_BUILD="\"${NAME}\"" \
  "${ORBSDK_ROOT}/tests/thread-local/main.cpp" -o "${W}/thread-local.elf"
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/thread-local.elf"
"${ORBSDK_BIN}/${ORBSDK_TARGET}-elf" build "${W}/thread-local.elf" --oelf "${W}/thread-local.oelf" --eboot "${W}/eboot.bin"
if [[ ${ORBSDK_TARGET} == orbis ]]; then
  "${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${W}/eboot.bin" --out-dir "${W}" --title-id "${TITLE_ID}" --title "thread_local ${NAME}" | grep '^pkg: '
else printf 'ok       %s\n' "${W}/eboot.bin"; fi

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build tests/sony-structs into a package for the PlayStation 4. A person installs and starts it and does what
# the screen says; the result is in the console's log. Commit first: the program prints the commit it was built from.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
[[ ${ORBSDK_TARGET} == orbis && -x ${ORBSDK_BIN}/orbis-clang++ && -f ${ORBSDK_SYSROOT}/usr/lib/liborbis.a ]] \
  || { printf 'INCOMPLETE  needs a built sysroot of the PlayStation 4\n' >&2; exit 4; }
TITLE_ID=ORBS00042; ONLY=()
# --dialog: only the keyboard dialog, to see which button enters a letter.
if [[ ${1:-} == --dialog ]]; then TITLE_ID=ORBS00043; ONLY=(-DSS_DIALOG_ONLY); fi
COMMIT="$(git -C "${ORBSDK_ROOT}" describe --always --dirty 2>/dev/null || echo unknown)"
W="${ORBSDK_WORK}/orbsdk-sony-structs"; mkdir -p "${W}"
"${ORBSDK_BIN}/orbis-clang++" -std=c++20 -O2 ${ONLY[@]+"${ONLY[@]}"} -Wall -Wextra -Werror -DSS_TITLE_ID="\"${TITLE_ID}\"" -DSS_COMMIT="\"${COMMIT}\"" \
  -DSS_PACKAGE="\"sony-structs-${TITLE_ID}\"" "${ORBSDK_ROOT}/tests/sony-structs/main.cpp" -o "${W}/sony-structs.elf" \
  -lSceVideoOut -lScePad -lSceUserService -lSceSysmodule -lSceCommonDialog -lSceImeDialog -lSceSystemService
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/sony-structs.elf"
"${ORBSDK_BIN}/orbis-elf" build "${W}/sony-structs.elf" --oelf "${W}/sony-structs.oelf" --eboot "${W}/eboot.bin"
printf 'commit   %s\n' "${COMMIT}"
"${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${W}/eboot.bin" --out-dir "${W}" --title-id "${TITLE_ID}" --title "orbsdk Sony structures" | grep '^pkg: '

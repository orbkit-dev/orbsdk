#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Build the crt: <outdir>/crt1.o for executables, <outdir>/crtlib.o for modules, and
# <outdir>/crttls.o for a module with thread-local variables. doc-19, doc-31, decision-37.
#
#   runtime/crt/build.sh <outdir>
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

OUTDIR="${1:?usage: build.sh <outdir>}"
SRC="${ORBSDK_ROOT}/runtime/crt"
mkdir -p "${OUTDIR}"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT

# Freestanding: the crt needs only the compiler's stddef.h and stdint.h, not the sysroot.
CC=("${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -ffreestanding -fPIC -O2
    -fno-stack-protector -funwind-tables -Wall -Wextra -Werror -std=c11)
[[ ${ORBSDK_TARGET} == orbis ]] || CC+=(-D__PROSPERO__=1)
"${CC[@]}" -c "${SRC}/start.S" -o "${TMP}/start.o"
"${CC[@]}" -fomit-frame-pointer -c "${SRC}/crt1.c" -o "${TMP}/crt1c.o"
"${ORBSDK_LLVM_BIN}/ld.lld" -r "${TMP}/start.o" "${TMP}/crt1c.o" -o "${OUTDIR}/crt1.o"
"${CC[@]}" -c "${SRC}/crtlib.c" -o "${OUTDIR}/crtlib.o"
"${CC[@]}" -fomit-frame-pointer -c "${SRC}/crttls.c" -o "${OUTDIR}/crttls.o"

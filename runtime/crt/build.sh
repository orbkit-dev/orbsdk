#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Build orbsdk's crt with the pinned LLVM. ORB-36.
#
#   usage: runtime/crt/build.sh <outdir> [-DKNOB ...]
#
# Writes <outdir>/crt1.o (executables) and <outdir>/crtlib.o (modules). Extra -D options select a
# probe variant of crt1 (see crt1.c). Called by scripts/build-sysroot.sh, which is its only caller;
# tests/g1-smoke/build.sh uses the crt objects from the sysroot and only runs check-elf.sh.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

OUTDIR="${1:?usage: build.sh <outdir> [-DKNOB ...]}"; shift
for d in "$@"; do [[ ${d} == -D* ]] || { printf 'not a -D option: %s\n' "${d}" >&2; exit 2; }; done
SRC="${ORBSDK_ROOT}/runtime/crt"
mkdir -p "${OUTDIR}"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT

# Freestanding: the crt needs only the compiler's stddef.h and stdint.h, not the sysroot.
CC=("${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -ffreestanding -fPIC -O2
    -fno-stack-protector -funwind-tables -Wall -Wextra -Werror -std=c11)
[[ ${ORBSDK_TARGET} == orbis ]] || CC+=(-D__PROSPERO__=1)
"${CC[@]}" -c "${SRC}/start.S" -o "${TMP}/start.o"
"${CC[@]}" -fomit-frame-pointer "$@" -c "${SRC}/crt1.c" -o "${TMP}/crt1c.o"
"${ORBSDK_LLVM_BIN}/ld.lld" -r "${TMP}/start.o" "${TMP}/crt1c.o" -o "${OUTDIR}/crt1.o"
"${CC[@]}" -c "${SRC}/crtlib.c" -o "${OUTDIR}/crtlib.o"

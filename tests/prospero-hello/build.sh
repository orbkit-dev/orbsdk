#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the G3 program as a folder title: <out>/ORBS00030/{eboot.bin,sce_module,sce_sys}. ORB-101, doc-29.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/prospero-hello/build.sh [-DKNOB ...]    options go to the compiler, for hello.c and crt1.c
set -euo pipefail
ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
export ORBSDK_TARGET
for d in "$@"; do [[ ${d} == -D* ]] || { sed -n '9p' "$0" >&2; exit 2; }; done
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
HERE="${ORBSDK_ROOT}/tests/prospero-hello"; W="${ORBSDK_WORK}/orbsdk-g3-hello"; T="${W}/ORBS00030"
LIB="${ORBSDK_SYSROOT}/usr/lib"
[[ -x ${ORBSDK_BIN}/prospero-clang && -f ${LIB}/crt1.o ]] \
  || { printf 'INCOMPLETE  no PS5 sysroot; run ORBSDK_TARGET=prospero scripts/build-sysroot.sh\n' >&2; exit 4; }
rm -rf "${W}"; mkdir -p "${T}/sce_sys"
bash "${ORBSDK_ROOT}/runtime/crt/build.sh" "${W}/crt" "$@"
"${ORBSDK_BIN}/prospero-clang" -std=c11 -O2 -Wall -Wextra -Werror -ffreestanding "$@" -c "${HERE}/hello.c" -o "${W}/hello.o"
STUBS=("${LIB}/libkernel.so"); [[ " $* " == *NO_LIBC_INTERNAL* ]] || STUBS+=("${LIB}/libSceLibcInternal.so")
"${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 -pie --script="${LIB}/ldscripts/prospero.ld" -z max-page-size=0x4000 \
  --eh-frame-hdr --hash-style=sysv -z nodynamic-undefined-weak "${W}/hello.o" "${W}/crt/crt1.o" "${STUBS[@]}" -o "${W}/hello.elf"
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/hello.elf"
cp "${HERE}/sce_sys/param.json" "${T}/sce_sys/"
python3 "${ORBSDK_ROOT}/tools/gen-icon0.py" --title-id ORBS00030 --out "${T}/sce_sys/icon0.png"
[[ -x ${ORBSDK_BIN}/prospero-elf ]] || { printf 'INCOMPLETE  linked, but no prospero-elf to write the image (ORB-99)\n' >&2; exit 4; }
"${ORBSDK_BIN}/prospero-elf" build "${W}/hello.elf" --oelf "${W}/hello.oelf" --eboot "${T}/eboot.bin" || die "the image was not written"
bash "${ORBSDK_ROOT}/runtime/sce-module/build.sh" "${T}/sce_module"
printf 'ok       %s\n' "${T}"

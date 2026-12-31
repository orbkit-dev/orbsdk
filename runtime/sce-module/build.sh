#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Build the modules that a package ships in sce_module/: libc.prx and libSceFios2.prx, and libc.prx alone for the
# PlayStation 5 (doc-29). Both are stub.c. doc-12.
#
#   runtime/sce-module/build.sh <outdir>
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

OUTDIR="${1:?usage: build.sh <outdir>}"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

SRC="${ORBSDK_ROOT}/runtime/sce-module"
[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-elf && -f ${ORBSDK_SYSROOT}/usr/lib/crtlib.o ]] || incomplete "no sysroot; run scripts/build-sdk.sh"

mkdir -p "${OUTDIR}"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT

# Not the driver's -shared, which puts the whole C and C++ library into a module that must export nothing. The linker's
# message about _start is expected: a module has no entry point.
L="${ORBSDK_SYSROOT}/usr/lib"

# prospero.ld needs a read-only segment without code, and a crtlib.o that knows its parameters.
NAMES=(libc libSceFios2); LAYOUT=(-Wl,--no-rosegment)
[[ ${ORBSDK_TARGET} == orbis ]] || { NAMES=(libc); LAYOUT=(-Wl,--hash-style=sysv); }

for name in "${NAMES[@]}"; do
  "${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -fuse-ld=lld -shared -fPIC -ffreestanding \
    -nostdlib -O2 -Wall -Wextra -Werror -std=c11 -DORBSDK_SCE_MODULE_NAME="\"${name}\"" \
    -Wl,-Bsymbolic -Wl,--no-undefined -Wl,-m,elf_x86_64 \
    -Wl,--script="${L}/ldscripts/${ORBSDK_TARGET}.ld" -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr "${LAYOUT[@]}" \
    -o "${TMP}/${name}.elf" "${SRC}/stub.c" "${L}/crtlib.o" -L"${L}" -lkernel 2>&1 \
    | grep -v "cannot find entry symbol _start" || true
  [[ -s ${TMP}/${name}.elf ]] || die "the ${name} module did not link"

  "${ORBSDK_BIN}/${ORBSDK_TARGET}-elf" build "${TMP}/${name}.elf" --oelf "${TMP}/${name}.oelf" \
    --prx "${TMP}/${name}.prx" --module-name "${name}" --lib-name "${name}" >/dev/null \
    || die "orbis-elf refused the ${name} module"

  # One import, libkernel's. More means that a library was linked into the stub.
  dump="$(python3 "${ORBSDK_ROOT}/tools/orbis-elf.py" dump "${TMP}/${name}.prx")"
  imports="$(grep -c '^  import  ' <<<"${dump}" || true)"
  [[ ${imports} == 1 ]] || die "${name} imports ${imports} symbols, expected 1"
  grep -q '^  import  .*libkernel.*sceKernelDebugOutText' <<<"${dump}" \
    || die "${name}'s one import is not libkernel's sceKernelDebugOutText"
  grep -q "^  module      {'name': '${name}'" <<<"${dump}" || die "the module is not named ${name}"

  mv "${TMP}/${name}.prx" "${OUTDIR}/${name}.prx"
  printf 'ok       sce_module/%s.prx (%s), one import, named %s\n' \
    "${name}" "$(du -h "${OUTDIR}/${name}.prx" | cut -f1)" "${name}"
done

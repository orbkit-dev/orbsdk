#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Build the modules a package ships in sce_module/. ORB-79.4; see doc-12 for why a package needs them
# and runtime/sce-module/stub.c for why they implement nothing.
#
#   usage: runtime/sce-module/build.sh <outdir>
#
# Writes <outdir>/libc.prx and <outdir>/libSceFios2.prx, both from stub.c, which differ only in the
# name they publish. Called by scripts/build-sysroot.sh, which stages the result into the sysroot so
# that tools/make-pkg.sh finds them without knowing this directory exists.
#
# ⚠ libSceFios2 IS REQUIRED UNCONDITIONALLY, which is not what this task first assumed. Measured
# 2026-09-23: a package shipping libc.prx and no Fios2 dies at EXEC on Fios2 whether that libc is the
# SDK's stub or this one, exactly as an empty directory does. Which component asks for Fios2 is not
# established; that it asks, and that the file must be present, is.
#
# For prospero only libc.prx is built: titles that run ship that one alone (doc-29).
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

OUTDIR="${1:?usage: build.sh <outdir>}"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

SRC="${ORBSDK_ROOT}/runtime/sce-module"
[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang ]] || incomplete "no driver at ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang; run scripts/build-sysroot.sh"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"

mkdir -p "${OUTDIR}"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT

# ⚠ NOT orbis-clang -shared. That link force-loads liborbis-compat, liborbis, libc++, libm and the C
# library through orbis-module.cfg's -u list, and the result was measured at 1 081 760 bytes with 117
# imports and 1440 exports — a module that exports the whole C++ runtime under the name `libc`, which is
# precisely the hazard stub.c's comment describes. The link here is freestanding and names its inputs.
#
# crtlib.o still comes in, because the loader calls DT_INIT and that is where _init lives (doc-15).
# -fuse-ld=lld is explicit: without a config file the pinned clang picks the host linker, which answers
# "unknown options: --eh-frame-hdr -shared ...".
#
# "cannot find entry symbol _start" is expected — a module has no entry point.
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

  # ⚠ --module-name, not the file stem: occupying the name the loader looks up is the whole point.
  "${ORBSDK_BIN}/${ORBSDK_TARGET}-elf" build "${TMP}/${name}.elf" --oelf "${TMP}/${name}.oelf" \
    --prx "${TMP}/${name}.prx" --module-name "${name}" --lib-name "${name}" >/dev/null \
    || die "orbis-elf refused the ${name} module"

  # ⚠ EXACTLY ONE IMPORT, AND IT MUST BE libkernel's. This is the check that keeps these stubs stubs:
  # the first time somebody links one the ordinary way it gains a hundred, and a module named `libc`
  # that exports the C++ runtime is the hazard stub.c describes — a NID is computed from
  # name#library#module, so its `fopen` would be Sony's `fopen`.
  #
  # Two spaces in the pattern: `import libs [...]` is one line and every imported symbol is another, so
  # the looser pattern makes one import read as two.
  dump="$(python3 "${ORBSDK_ROOT}/tools/orbis-elf.py" dump "${TMP}/${name}.prx")"
  imports="$(grep -c '^  import  ' <<<"${dump}" || true)"
  [[ ${imports} == 1 ]] || die "${name} imports ${imports} symbols, expected 1 (ORB-79.4)"
  grep -q '^  import  .*libkernel.*sceKernelDebugOutText' <<<"${dump}" \
    || die "${name}'s one import is not libkernel's sceKernelDebugOutText"
  grep -q "^  module      {'name': '${name}'" <<<"${dump}" || die "the module is not named ${name}"

  mv "${TMP}/${name}.prx" "${OUTDIR}/${name}.prx"
  printf 'ok       sce_module/%s.prx (%s), one import, named %s\n' \
    "${name}" "$(du -h "${OUTDIR}/${name}.prx" | cut -f1)" "${name}"
done

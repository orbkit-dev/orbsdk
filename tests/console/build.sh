#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the console test for the console of ORBSDK_TARGET: a package for the PlayStation 4, and for the PlayStation 5 a
# title's directory to copy to /data/homebrew. doc-41 has what it checks and how to read the result.
#
#   tests/console/build.sh [--jemalloc-debug]
#
#   --jemalloc-debug   with the C library of scripts/build-libc.sh --jemalloc-debug
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

LIBC=()
case "${1:-}" in
  '') ;;
  --jemalloc-debug)
    LIBC=(-L"${ORBSDK_BUILD}/libc-debug")
    [[ -s ${ORBSDK_BUILD}/libc-debug/libc.a ]] || incomplete "no debug libc; run scripts/build-libc.sh --jemalloc-debug" ;;
  *) orbsdk_usage "$0" >&2; exit 2 ;;
esac
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sdk.sh"

HERE="${ORBSDK_ROOT}/tests/console"
T="${ORBSDK_TARGET}"
CC="${ORBSDK_BIN}/${T}-clang"
ELF="${ORBSDK_BIN}/${T}-elf"
W="${ORBSDK_WORK}/orbsdk-console-test/${T}"
rm -rf "${W:?}"; mkdir -p "${W}"
COMMIT="$(git -C "${ORBSDK_ROOT}" describe --always --dirty 2>/dev/null || echo unknown)"
FLAGS=(-O2 -Wall -Wextra -Werror)

# --- the program. libc.c is first, so that its variable starts the thread-local block ---
"${CC}" "${FLAGS[@]}" -std=c11 -c "${HERE}/libc.c" -o "${W}/libc.o"
"${CC}" "${FLAGS[@]}" -std=c11 -c "${HERE}/exports.c" -o "${W}/exports.o"
OBJECTS=("${W}/libc.o" "${W}/exports.o")
for f in main cxx files signals threads network modules; do
  extra=(); [[ ${f} != signals ]] || extra=(-mavx)
  "${CC}++" "${FLAGS[@]}" -std=c++20 ${extra[@]+"${extra[@]}"} -DTEST_BUILD="\"${COMMIT}\"" -c "${HERE}/${f}.cpp" -o "${W}/${f}.o"
  OBJECTS+=("${W}/${f}.o")
done
"${CC}++" "${OBJECTS[@]}" ${LIBC[@]+"${LIBC[@]}"} -o "${W}/test.elf"
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/test.elf"
"${ORBSDK_LLVM_BIN}/llvm-readelf" -sW "${W}/test.elf" | awk '$4 == "TLS" && $8 == "tls_probe" && $2 + 0 == 0 { f = 1 } END { exit !f }' \
  || die "tls_probe does not start the thread-local block"

if [[ ${T} == prospero ]]; then
  "${ELF}" build "${W}/test.elf" --oelf "${W}/test.oelf" --eboot "${W}/eboot.bin" >/dev/null
  python3 "${ORBSDK_ROOT}/tools/gen-icon0.py" --title-id ORBS00030 --out "${W}/icon0.png"
  "${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${W}/eboot.bin" --out-dir "${W}" --title-id ORBS00030 --title "orbsdk console test" \
    --content-label ORBSDKCONSOLTEST --icon "${W}/icon0.png" | sed -n 's/^app: /ok       /p'
  exit 0
fi

# --- what the program offers to a module, and the modules (decision-23, decision-24) ---
"${ELF}" build "${W}/test.elf" --oelf "${W}/test.oelf" --eboot "${W}/eboot.bin" --lib-name libtesthost \
  --export-list "${HERE}/exports.txt" --emit-import-db "${W}/hostdb" >/dev/null
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${W}/hostdb" --out "${W}/stubs" --llvm-bin "${ORBSDK_LLVM_BIN}" >/dev/null
"${CC}" "${FLAGS[@]}" -c "${HERE}/module/module.c" -o "${W}/module.o"
"${CC}++" "${FLAGS[@]}" -std=c++17 -c "${HERE}/module/module_cxx.cpp" -o "${W}/module_cxx.o"
"${CC}" "${FLAGS[@]}" -c "${HERE}/module/importer.c" -o "${W}/importer.o"
module() { # module <name> <link input>...
  local name="$1"; shift
  # The linker's message about _start is expected: a module has no entry point.
  "${CC}++" -shared "$@" -o "${W}/${name}.elf" 2> "${W}/${name}.log" || { cat "${W}/${name}.log" >&2; die "${name} does not link"; }
  bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" module "${W}/${name}.elf"
  "${ELF}" build "${W}/${name}.elf" --oelf "${W}/${name}.oelf" --prx "${W}/${name}.prx" --nids "${ORBSDK_ROOT}/nids" --nids "${W}/hostdb" >/dev/null
}
module testmod "${W}/module.o" "${W}/module_cxx.o"
module importer "${W}/importer.o" -L"${W}/stubs" -ltesthost
FRESH=()
for n in 24 200; do
  "${CC}" "${FLAGS[@]}" -DFRESH_SIZE=${n} -c "${HERE}/module/fresh.c" -o "${W}/fresh${n}.o"
  module "fresh${n}" "${W}/fresh${n}.o"
  FRESH+=(--extra "${W}/fresh${n}.prx:fresh${n}.prx")
done

"${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${W}/eboot.bin" --out-dir "${W}" --title-id ORBS00041 --title "orbsdk console test" \
  --extra "${W}/testmod.prx:testmod.prx" --extra "${W}/importer.prx:importer.prx" "${FRESH[@]}" | sed -n 's/^pkg: /ok       /p'

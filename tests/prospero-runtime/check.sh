#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The PlayStation 5's runtime and what prospero-clang links by default (doc-33). No console needed.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
export ORBSDK_TARGET
RC=0; ok() { printf 'ok       %s\n' "$*"; }; die() { printf 'FAILED   %s\n' "$*" >&2; RC=1; }
LIB="${ORBSDK_SYSROOT}/usr/lib"; NM="${ORBSDK_LLVM_BIN}/llvm-nm"
[[ -x ${ORBSDK_BIN}/prospero-clang++ && -f ${LIB}/liborbis.a && -f ${LIB}/libc++.a ]] \
  || { printf 'INCOMPLETE  no PS5 runtime; run ORBSDK_TARGET=prospero scripts/build-sdk.sh\n' >&2; exit 4; }
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

# --- 1. programs, with no flag but the language's ----------------------------------------------------
cat > "${W}/cxx.cpp" <<'EOF'
#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <thread>
int main() {
  std::thread([] { try { throw std::runtime_error("x"); } catch (const std::exception& e) { std::cout << e.what(); } }).join();
  return std::filesystem::exists("/app0") ? 0 : 1;
}
EOF
"${ORBSDK_BIN}/prospero-clang++" -std=c++20 -O2 "${W}/cxx.cpp" -o "${W}/cxx.elf" || die "a C++20 program does not link"
printf '#include <stdio.h>\nint main(void) { printf("%%d\\n", 1); return 0; }\n' > "${W}/c.c"
"${ORBSDK_BIN}/prospero-clang" "${W}/c.c" -o "${W}/c.elf" || die "a C program does not link"
printf '#include <stdlib.h>\nint module_fn(int n) { void *p = malloc(n); free(p); return p != 0; }\n' > "${W}/m.c"
"${ORBSDK_BIN}/prospero-clang" -shared "${W}/m.c" -o "${W}/m.elf" || die "a module does not link"
for f in c cxx; do "${ORBSDK_BIN}/prospero-elf" build "${W}/${f}.elf" --oelf "${W}/${f}.oelf" --eboot "${W}/${f}.self" > /dev/null || die "prospero-elf: ${f}"; done
"${ORBSDK_BIN}/prospero-elf" build "${W}/m.elf" --oelf "${W}/m.oelf" --prx "${W}/m.prx" > /dev/null || die "prospero-elf: the module"
(( RC )) && exit 1
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" check --db "${ORBSDK_ROOT}/nids/prospero" "${W}"/{c,cxx,m}.oelf > /dev/null || die "an import is not in nids/prospero"
PYTHONPATH="${ORBSDK_ROOT}/tools/nids" PYTHONDONTWRITEBYTECODE=1 python3 - "${W}" <<'EOF' && ok "a C program, a C++20 program and a module link, and Sony's C library gives them one name at most" || die "the imports"
import sys
from nid import nid
from sceelf import SceElf
for f, want in (("c", [nid("Need_sceLibcInternal")]), ("cxx", [nid("Need_sceLibcInternal")]), ("m", [])):
    got = [s["nid"] for s in SceElf(f"{sys.argv[1]}/{f}.oelf").imports() if s["lib"] == "libSceLibcInternal"]
    assert got == want, (f, got)
EOF

# --- 2. the control: what our C library lacks is an error, and is not taken from Sony's --------------
"${NM}" -D --defined-only "${LIB}/libSceLibcInternal.so" | grep ' _Stoul$' > /dev/null || die "the control's function is not in Sony's library"
printf 'int _Stoul(void);\nint main(void) { return _Stoul(); }\n' > "${W}/n.c"
if "${ORBSDK_BIN}/prospero-clang" "${W}/n.c" -o "${W}/n.elf" 2> "${W}/n.log"; then die "a function only Sony's C library has was linked"
elif grep -q 'undefined symbol: _Stoul' "${W}/n.log"; then ok "a function that only Sony's C library has does not link"
else die "the control failed for another reason"; fi

# --- 3. the archives --------------------------------------------------------------------------------
[[ -z $("${NM}" --defined-only "${LIB}/liborbis.a" 2>/dev/null | grep -i imedialog) ]] || die "liborbis.a has the IME dialog, whose structures are not known"
[[ -s ${ORBSDK_SYSROOT}/sce_module/libc.prx && ! -e ${ORBSDK_SYSROOT}/sce_module/libSceFios2.prx ]] || die "sce_module is not the PS5's"
(( RC )) || ok "liborbis and sce_module are the PlayStation 5's"
(( RC )) || printf 'PASS    prospero-runtime\n'
exit "${RC}"

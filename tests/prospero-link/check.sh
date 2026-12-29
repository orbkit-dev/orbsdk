#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# What prospero.ld and the PS5's crt make of a program and a module: the segments and the parameters that
# system images of firmware 13.60 have. ORB-100, doc-31.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -uo pipefail
ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
(( $# == 0 )) || { sed -n '8p' "$0" >&2; exit 2; }
RC=0
die() { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()  { printf 'ok       %s\n' "$*"; }
LIB="${ORBSDK_SYSROOT}/usr/lib"; CC="${ORBSDK_BIN}/prospero-clang"
[[ -x ${CC} && -f ${LIB}/crt1.o && -f ${LIB}/libkernel.so ]] \
  || { printf 'INCOMPLETE  no PS5 sysroot; run ORBSDK_TARGET=prospero scripts/build-sysroot.sh\n' >&2; exit 4; }
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
export ORBSDK_TARGET

cat > "${W}/exe.c" <<'EOF'
int sceKernelUsleep(unsigned);
char **environ; const char *__progname;
int atexit(void (*f)(void)) { (void)f; return 0; }
__attribute__((noreturn)) void exit(int c) { for (;;) sceKernelUsleep((unsigned)c); }
#ifndef BARE
static volatile int counter = 7, zero[5000];
static const char *const names[] = { "a", "b" };
static __thread volatile int tls_a = 5, tls_b;
__attribute__((constructor)) static void ctor(void) { counter++; }
int main(int argc, char **argv) { (void)argv; tls_b = argc; zero[argc] = tls_a; return names[counter & 1][0]; }
#else
int main(void) { return 0; }
#endif
EOF
printf 'int sceKernelUsleep(unsigned);\nint f(int a) { return sceKernelUsleep((unsigned)a); }\n' > "${W}/mod.c"
link() { # link <out> <crt object> <object> <mode...>
  local out="$1" crt="$2" obj="$3"; shift 3
  "${ORBSDK_LLVM_BIN}/ld.lld" -m elf_x86_64 --script="${SCRIPT:-${LIB}/ldscripts/prospero.ld}" -z max-page-size=0x4000 \
    --eh-frame-hdr --hash-style=sysv -z nodynamic-undefined-weak "$@" "${obj}" "${LIB}/${crt}" "${LIB}"/{libkernel,libSceLibcInternal}.so \
    -o "${out}" >"${W}/log" 2>&1 || { die "$(basename "${out}") does not link: $(head -2 "${W}/log")"; return 1; }
}
"${CC}" -O2 -c "${W}/exe.c" -o "${W}/exe.o" && "${CC}" -O2 -DBARE -c "${W}/exe.c" -o "${W}/bare.o" \
  && "${CC}" -O2 -c "${W}/mod.c" -o "${W}/mod.o" || die "the test sources do not compile"
link "${W}/full.elf" crt1.o "${W}/exe.o" -pie
link "${W}/bare.elf" crt1.o "${W}/bare.o" -pie
link "${W}/module.elf" crtlib.o "${W}/mod.o" -shared -Bsymbolic --no-undefined

# The rules of doc-31 section 1, for what the linker decides.
layout() {
  python3 -B - "$1" <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
phoff, n = struct.unpack_from("<Q", d, 32)[0], struct.unpack_from("<H", d, 56)[0]
entry = struct.unpack_from("<Q", d, 24)[0]
ph = [struct.unpack_from("<IIQQQQQQ", d, phoff + 56 * i) for i in range(n)]      # type flags off va pa fsz msz align
LOAD, DYN, TLS, EH, RELRO = 1, 2, 7, 0x6474E550, 0x6474E552
def need(ok, what):
    if not ok:
        sys.exit(what)
need([(p[0], p[1]) for p in ph] == [(LOAD, 1), (LOAD, 4), (EH, 4), (LOAD, 6), (RELRO, 4), (TLS, 4), (LOAD, 6), (LOAD, 0), (DYN, 6)],
     f"segments are {[(hex(p[0]), p[1]) for p in ph]}")
x, r, rel, rw, tab = [p for p in ph if p[0] == LOAD]
need(x[2] == 0x4000 and x[3] == 0, "code is not at file offset 0x4000 and address 0")
need(x[3] <= entry < x[3] + x[5], "the entry point is not in the code")
for p in (x, r, rel, rw, tab):
    need(p[7] == 0x4000 and (p[3] - p[2]) % 0x4000 == 0, f"segment at {p[3]:#x} is not congruent")
up = lambda v: (v + 0x3FFF) & ~0x3FFF
for a, b in ((x, r), (r, rel), (rel, rw)):
    need(b[3] == up(a[3] + a[6]) and b[3] % 0x4000 == 0, f"segment at {b[3]:#x} is not on the next page")
need((rel[3] + rel[6]) % 0x4000 == 0, "RELRO does not end on a page")
g = next(p for p in ph if p[0] == RELRO)
need(g[2:7] == rel[2:7], "PT_GNU_RELRO is not the RELRO segment")
need(0 <= tab[3] - (rw[3] + rw[6]) < 16, "the tables do not follow .bss")
dy = next(p for p in ph if p[0] == DYN)
need(dy[3] + dy[5] == tab[3] + tab[5], "PT_DYNAMIC does not end the tables")
tags = dict(struct.unpack_from("<QQ", d, dy[2] + 16 * i) for i in range(dy[5] // 16))
order = [tags[t] for t in (5, 6, 23, 7, 4)]
need(order == sorted(order) and order[0] == tab[3], "the tables are not strings, symbols, JMPREL, RELA, hash")
need(rel[3] <= tags[3] < rel[3] + rel[5], "the GOT is not in RELRO")
EOF
}
for f in full bare module; do
  why="$(layout "${W}/${f}.elf" 2>&1)" && ok "${f}: the segments are a system image's" || die "${f}: ${why}"
done
crt="$( { bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/full.elf" && bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" module "${W}/module.elf"; } 2>&1)" \
  && printf '%s\n' "${crt}" || die "${crt}"

# The control: the alignment that an empty section takes with it (doc-31 section 5) is noticed.
sed -e '/^  \. = ALIGN(0x4000);$/d' "${LIB}/ldscripts/prospero.ld" > "${W}/bad.ld"
SCRIPT="${W}/bad.ld" link "${W}/bad.elf" crtlib.o "${W}/mod.o" -shared -Bsymbolic --no-undefined
layout "${W}/bad.elf" >/dev/null 2>&1 && die "a script without page alignment passes" || ok "a script without page alignment is noticed"

(( RC == 0 )) && printf 'PASS    prospero-link\n'
exit "${RC}"

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# orbis-elf's PlayStation 5 images keep every rule of doc-31, their containers hold the same bytes, and an
# image that breaks a rule is noticed. ORB-99, doc-32. Nothing here says that a console accepts one.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/prospero-elf/check.sh [--dump <dir>]
#
# --dump  also apply the same rules to the images of a decrypted firmware, which is what they were read off
set -uo pipefail
export ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
DUMP=""
while [[ $# -gt 0 ]]; do
  case "$1" in --dump) shift; DUMP="${1:?}" ;; *) sed -n '8,12p' "$0" >&2; exit 2 ;; esac; shift
done
RC=0
die() { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()  { printf 'ok       %s\n' "$*"; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
LIB="${ORBSDK_SYSROOT}/usr/lib"
[[ -x ${ORBSDK_BIN}/prospero-elf && -s ${LIB}/crt1.o && -s ${LIB}/libkernel.so ]] \
  || incomplete "no PS5 sysroot with a prospero-elf; run ORBSDK_TARGET=prospero scripts/build-sdk.sh"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="${ORBSDK_ROOT}/tools/nids:${W}"
CC=("${ORBSDK_BIN}/prospero-clang" -O1 -c); LLD="${ORBSDK_LLVM_BIN}/ld.lld"; ELF="${ORBSDK_BIN}/prospero-elf"
LINK=("${LLD}" -m elf_x86_64 "--script=${ORBSDK_ROOT}/sysroot/ldscripts/prospero.ld" -z max-page-size=0x4000
      --eh-frame-hdr --hash-style=sysv -z nodynamic-undefined-weak)
MODULE=(-shared -Bsymbolic --no-undefined)

# --- the rules of doc-31. Every number is written out again, so that a wrong one in the tool is not
# compared with itself. rules() holds for system images too, and --dump shows it.
cat > "${W}/rules.py" <<'EOF'
import re, struct
AL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-"
SEGMENTS = [(1, 1), (1, 4), (0x6474E550, 4), (1, 6), (0x6474E552, 4), (7, 4), (None, 4), (1, 6), (1, 0),
            (4, 0), (2, 6), (0x6FFFFF00, 0), (0x6FFFFF01, 0), (4, 0)]
TAIL = [7, 8, 9, 0x6FFFFFF9, 23, 2, 3, 20, 6, 11, 5, 10, 4, 32, 33, 25, 27, 26, 28, 12, 13, 0x6100003F, 0x6100003D, 0]

def number(s):
    v = 0
    for c in s:
        v = v * 64 + AL.index(c)
    return v

def sysv(s):
    h = 0
    for c in s.encode():
        h = ((h << 4) + c) & 0xFFFFFFFF
        g = h & 0xF0000000
        h = (h ^ (g >> 24)) & ~g & 0xFFFFFFFF
    return h

class Image:
    def __init__(self, d):
        self.d = d
        (self.type, self.machine, self.version, self.entry, self.phoff, self.shoff, self.flags, self.ehsize,
         self.phentsize, self.phnum, self.shentsize, self.shnum, self.shstrndx) = struct.unpack_from("<HHIQQQIHHHHHH", d, 16)
        self.ph = [struct.unpack_from("<IIQQQQQQ", d, self.phoff + 56 * i) for i in range(self.phnum)]
        dyn = [p for p in self.ph if p[0] == 2][0]
        self.dyn = [struct.unpack_from("<QQ", d, dyn[2] + 16 * i) for i in range(dyn[5] // 16)]
        self.tag = {}
        for t, v in self.dyn:
            self.tag.setdefault(t, v)
    def at(self, a):
        for p in self.ph:
            if p[0] == 1 and p[3] <= a < p[3] + p[5]:
                return p[2] + a - p[3]
        raise ValueError(f"address {a:#x} is in no PT_LOAD")
    def string(self, o):
        s = self.at(self.tag[5]) + o
        return self.d[s:self.d.index(b"\0", s)].decode()
    def symbols(self):
        s = self.at(self.tag[6])
        return [struct.unpack_from("<IBBHQQ", self.d, s + 24 * i) for i in range(self.tag[0x6100003F] // 24)]
    def relocs(self, table, size):
        s = self.at(self.tag[table]) if self.tag[size] else 0
        for i in range(self.tag[size] // 24):
            off, info, add = struct.unpack_from("<QQq", self.d, s + 24 * i)
            yield off, info >> 32, info & 0xFFFFFFFF, add

def rules(d, names):
    """What the image breaks, as a list of sentences. names: NID -> name, for the hash of imports."""
    bad = []
    def ck(c, m):
        if not c: bad.append(m)
    e = Image(d)
    program = e.type == 0xFE10
    ck(e.type in (0xFE10, 0xFE18), f"e_type {e.type:#x}")
    ck(d[:8] == b"\x7fELF\x02\x01\x01\x09" and not any(d[9:16]), "e_ident")
    ck(d[8] == 2 if program else d[8] in (1, 2, 3), f"EI_ABIVERSION {d[8]}")
    ck((e.version, e.phoff, e.flags, e.ehsize, e.phentsize) == (1, 64, 0, 64, 56), "a header field")
    param = 0x61000001 if program else 0x61000002
    if [p[:2] for p in e.ph] != [(t or param, f) for t, f in SEGMENTS]:
        return bad + ["the segments, their order or their flags"]
    text, ro, eh, relro, gnurelro, tls, par, data, tab, note, dyn, path, ver, note2 = e.ph
    ck(not any(d[64 + 56 * 14:0x4000]), "something between the program headers and the first segment")
    for p in e.ph:
        ck(p[3] == p[4], "p_paddr is not p_vaddr")
    loads = (text, ro, relro, data, tab)
    for p in loads:
        ck(p[7] == 0x4000 and (p[3] - p[2]) % 0x4000 == 0, "a PT_LOAD's alignment")
    ck((text[2], text[3]) == (0x4000, 0), "the code is not at address 0, offset 0x4000")
    page = lambda v: -(-v // 0x4000) * 0x4000
    for a, b in ((text, ro), (ro, relro), (relro, data)):
        ck(b[3] == page(a[3] + a[6]), "a segment is not on the first page after the one before")
    for a, b in zip(loads, loads[1:]):
        ck(b[2] >= a[2] + a[5], "file order is not address order")
    ck((relro[3] + relro[6]) % 0x4000 == 0, "the RELRO segment does not end on a page")
    ck(gnurelro[2:] == relro[2:7] + (1,), "PT_GNU_RELRO is not segment 4 with alignment 1")
    ck(tls[7] in (0, 1, 4, 8, 16, 32) and (tls[6] or not any(tls[2:6])), "PT_TLS")
    ck(relro[3] <= par[3] and par[3] + par[5] <= relro[3] + relro[5] and par[7] == 8, "the parameters' segment")
    ck(par[5] == par[6] == struct.unpack_from("<Q", d, par[2])[0] == (0x60 if program else 0x20), "the parameters' size")
    ck(d[par[2] + 8:par[2] + 12] == (b"ORBI" if program else bytes.fromhex("bff4133c")), "the parameters' magic")
    ck(data[5] > 0, "an empty data segment")
    ck(tab[3] == (data[3] + data[6] + 15) & ~15 and tab[5] == tab[6], "the tables do not start 0 to 15 bytes after .bss")
    ck(tab[2] - data[2] - data[5] < 0x4000, "the tables are not at the next congruent offset")
    ck(e.entry < text[5] if program else e.entry <= text[5], "the entry point")
    ck(max(p[2] + p[5] for p in e.ph) == len(d) or e.shoff, "the file does not end with its last segment")

    # Inside the tables.
    T = e.tag
    order = [t for t, _ in e.dyn]
    m = re.fullmatch("((?:NM?(?:La)+)*)(S?)(OF)((?:Ea)*)(.*)", "".join(
        {1: "N", 0x61000045: "M", 0x61000049: "L", 0x61000019: "a", 14: "S", 0x61000043: "O", 0x61000041: "F",
         0x61000047: "E", 0x61000017: "a"}.get(t, ".") for t in order))
    ck(m, "the order of the module and library tags")
    if m:
        rest = order[m.start(5):]
        ck([t for t in rest if t not in (12, 13, 21)] == [t for t in TAIL if t not in (12, 13)]
           and [t for t in rest if t in (12, 13)] in ([12, 13], []), "the order of the other tags")
    if bad:
        return bad
    ck(T[5] == tab[3] and T[6] == (T[5] + T[10] + 7) & ~7, "the string table or the symbol table is elsewhere")
    ck(T[23] == T[6] + T[0x6100003F] and T[7] == T[23] + T[2] and T[4] == T[7] + T[8], "the tables are not in order")
    ck(note[3] == T[4] + T[0x6100003D] and dyn[3] == note[3] + 40, "the build id does not follow the hash")
    ck(note[5:] == (36, 36, 4) and d[note[2]:note[2] + 16] == struct.pack("<III4s", 4, 20, 3, b"GNU\0"), "the build id")
    ck(dyn[3] + dyn[5] == tab[3] + tab[5] and dyn[5] == dyn[6] and dyn[7] == 8 and order.count(0) == 1, "PT_DYNAMIC")
    ck((T[9], T[11], T[20]) == (24, 24, 7), "an entry size")
    ck(not any(T[t] for t in (33, 25, 27, 26, 28)), "a constructor array in a tag")
    for t in (12, 13):
        ck(t not in T or T[t] < text[5], "DT_INIT or DT_FINI is outside the code")

    # Numbers.
    ids = lambda t: [v >> 48 for x, v in e.dyn if x == t]
    k = len(ids(0x61000049))
    ck(ids(0x61000043) == [0] and ids(0x61000045) == list(range(1, len(ids(0x61000045)) + 1)), "the modules' ids")
    ck(ids(0x61000049) == ids(0x61000019) == list(range(k)), "the import libraries' ids")
    ck(ids(0x61000047) == ids(0x61000017) == list(range(k, k + len(ids(0x61000047)))), "the export libraries' ids")
    ck({v & 0xFFFFFFFFFFFF for t, v in e.dyn if t == 0x61000019} <= {9, 1}, "an import library's attributes")
    ck({v & 0xFFFFFFFFFFFF for t, v in e.dyn if t == 0x61000017} <= {1}, "an export library's attributes")
    lib = {v >> 48: e.string(v & 0xFFFFFFFF) for t, v in e.dyn if t in (0x61000047, 0x61000049)}
    mod = {v >> 48: e.string(v & 0xFFFFFFFF) for t, v in e.dyn if t in (0x61000043, 0x61000045)}

    # Symbols and their hash.
    syms = e.symbols()
    n = len(syms)
    h = e.at(T[4])
    nb, nc = struct.unpack_from("<II", d, h)
    ck(nb == nc == n and T[0x6100003D] == (2 + nb + nc) * 4, "the hash table's size")
    ck(not any(syms[0]), "symbol 0 is not empty")
    if bad:
        return bad
    word = struct.unpack_from(f"<{2 * n}I", d, h + 8)
    bucket = {}
    for b in range(n):
        i, steps = word[b], 0
        while i and steps <= n:
            bucket.setdefault(i, b)
            i, steps = word[n + i], steps + 1
        ck(steps <= n, "a loop in the hash")
    misnamed = misplaced = imports = shape = 0
    for i, (nm, info, other, shndx, value, size) in enumerate(syms[1:], 1):
        p = e.string(nm).split("#")
        if len(p) != 3 or len(p[0]) != 11 or number(p[1]) not in lib or number(p[2]) not in mod:
            misnamed += 1
            continue
        l, o = number(p[1]), number(p[2])
        if shndx:
            shape += other != 3
            ck(l >= k and o == 0, "an export is not in an export library of module 0")
            want = f"{p[0]}#{lib[l]}#{mod[o]}"
        else:
            shape += (other, value, size) != (0, 0, 0)
            ck(l < k and o != 0, "an import is not in an import library of a needed module")
            want = names.get(p[0])
        if i not in bucket or want and sysv(want) % n != bucket[i]:
            misplaced += 1
    ck(not misnamed, f"{misnamed} symbols are not NID#library#module")
    ck(not shape, f"{shape} symbols have the wrong st_other, value or size")
    # 11 of 37,028 imports in system images are in another bucket than their known name's.
    ck(misplaced <= n // 100, f"{misplaced} symbols are not where their hash says")

    # Relocations.
    rela, jmp = list(e.relocs(7, 8)), list(e.relocs(23, 2))
    count = T[0x6FFFFFF9]
    ck(all(r[2] == 8 for r in rela[:count]) and all(r[2] in (1, 6, 16) for r in rela[count:]), "RELATIVE is not first, or not counted")
    ck([r[0] for r in rela[:count]] == sorted(r[0] for r in rela[:count]), "RELATIVE is not in address order")
    ck([(r[1], r[0]) for r in rela[count:]] == sorted((r[1], r[0]) for r in rela[count:]), "the rest is not in symbol order")
    ck(all(r[2] == 7 and r[3] == 0 for r in jmp), "DT_JMPREL")
    ck(all((r[1] == 0) == (r[2] == 16) and syms[r[1]][3] == 0 for r in rela[count:] + jmp), "a relocation's symbol")
    ck(all(any(p[3] <= r[0] < p[3] + p[6] for p in (relro, data)) for r in rela + jmp), "a relocation outside segments 4 and 8")
    ck(struct.unpack_from("<QQQ", d, e.at(T[3])) == (dyn[3], 0, 0), "the first GOT entry is not PT_DYNAMIC's address")
    ck(relro[3] <= T[3] < relro[3] + relro[5], "the GOT is not in RELRO")
    ck(all(struct.unpack_from("<Q", d, e.at(r[0]))[0] < text[5] for r in jmp), "a jump slot does not start in the code")

    # The file-only segments.
    size, length = struct.unpack_from("<II", d, path[2] + 4)
    s = d[path[2] + 12:path[2] + path[5]]
    ck(d[path[2]:path[2] + 4] == b"PATH" and size == path[5] - 8 and path[7] == 16 and path[2] % 16 == 0
       and s.index(b"\0") + 1 == length and not any(s[length:]) and len(s) - length < 4, "the PATH segment")
    ck(ver[6] == 0 and (not program or not any(ver[2:])), "the library version segment")
    ck(note2[3:5] == (0, 0) and note2[6:] == (0, 4) and note2[5] in (24, 48, 72, 96)
       and not any(d[note2[2]:note2[2] + note2[5]]), "the last note")
    return bad
EOF

# --- 1. an executable and a module, from the linker to the container --------------------------------
# libScePosix and libkernel are two libraries of one module, with another module's between them on the line.
cat > "${W}/exe.c" <<'EOF'
#include <unistd.h>
#include <sys/socket.h>
char **environ; const char *__progname;
int *__error(void); int sceAjmFinalize(unsigned);
extern long __stack_chk_guard;
long *guard = &__stack_chk_guard;
int data[4] = {1, 2, 3}; char bss[5001];
extern char _DYNAMIC[] __attribute__((visibility("hidden"))); char *dynamic = _DYNAMIC; /* as FreeBSD's libc */
int probe_exported(int a) { return a + 7; }
int atexit(void (*f)(void)) { (void)f; return 0; }
void exit(int c) { _exit(c); }
__attribute__((weak)) void _init(void) {}  /* crt1's, once it has them */
__attribute__((weak)) void _fini(void) {}
__attribute__((constructor)) static void construct(void) { getpid(); }
int main(int argc, char **argv) { (void)argv; bss[argc] = 1; sceAjmFinalize(0);
  return data[argc & 3] + bss[2] + *__error() + socket(1, 1, 0) + (int)*guard + (int)__stack_chk_guard; }
EOF
cat > "${W}/mod.c" <<'EOF'
#include <unistd.h>
int mod_first(int a) { return a + (int)getpid(); }
_Thread_local int mod_tls = 3; char mod_bss[4321];
int mod_data[4] = {1, 2, 3}; int *mod_ptr = &mod_data[1];
int mod_fn(int a) { return mod_first(a) + mod_bss[a] + mod_tls + *mod_ptr; }
EOF
# An executable without .data, and one with a library and a symbol that no database has.
printf '#include <unistd.h>\nchar **environ; const char *__progname;\nint atexit(void (*f)(void)) { (void)f; return 0; }\nvoid exit(int c) { _exit(c); }\nint main(void) { return 0; }\n' > "${W}/small.c"
printf '#include <unistd.h>\nchar **environ; const char *__progname; int orbsdk_nowhere(void);\nint atexit(void (*f)(void)) { (void)f; return 0; }\nvoid exit(int c) { _exit(c); }\nint main(void) { return orbsdk_nowhere(); }\n' > "${W}/nowhere.c"
printf 'int orbsdk_nowhere(void) { return 0; }\n' > "${W}/stub.c"
printf 'int probe_exported(int);\nint mod2_fn(void) { return probe_exported(1); }\n' > "${W}/mod2.c"
for f in exe mod small nowhere stub mod2; do "${CC[@]}" "${W}/${f}.c" -o "${W}/${f}.o" || die "${f}.c does not compile"; done
"${LINK[@]}" -pie "${W}/exe.o" "${LIB}"/{crt1.o,libScePosix.so,libSceAjm.so,libkernel.so,libSceLibcInternal.so} -o "${W}/exe.elf" || die "the executable does not link"
"${LINK[@]}" -pie "${W}/small.o" "${LIB}"/{crt1.o,libkernel.so,libSceLibcInternal.so} -o "${W}/small.elf" || die "the small executable does not link"
"${LINK[@]}" "${MODULE[@]}" "${W}/mod.o" "${LIB}"/{crtlib.o,libkernel.so} -o "${W}/mod.elf" 2>/dev/null || die "the module does not link"
mkdir "${W}/2"
for o in "${W}" "${W}/2"; do
  "${ELF}" build "${W}/exe.elf" --oelf "${o}/exe.oelf" --eboot "${o}/exe.self" > /dev/null &&
  "${ELF}" build "${W}/small.elf" --oelf "${o}/small.oelf" --eboot "${o}/small.self" > /dev/null &&
  "${ELF}" build "${W}/mod.elf" --oelf "${o}/mod.oelf" --prx "${o}/mod.self" > /dev/null || die "prospero-elf build"
done
(( RC )) && exit 1
for f in {exe,small,mod}.{oelf,self}; do cmp -s "${W}/${f}" "${W}/2/${f}" || die "two runs give a different ${f}"; done
(( RC )) || ok "an executable and a module are converted, and two runs give the same bytes"

# --- 2. the rules, and what the writer has to keep of its input --------------------------------------
python3 - "${W}" "${ORBSDK_ROOT}/nids/prospero" <<'EOF' && ok "both keep every rule of doc-31, and the code and data are the linker's" || die "the image"
import struct, sys
import db
from rules import Image, rules
w = sys.argv[1]
names = {s["nid"]: s["name"] for m in db.read_all(sys.argv[2]).values() for l in m["libraries"] for s in l["symbols"]}
for f in ("exe", "small", "mod"):
    a, d = open(f"{w}/{f}.elf", "rb").read(), open(f"{w}/{f}.oelf", "rb").read()
    bad = rules(d, names)
    assert not bad, (f, bad)
    i, o = Image(a), Image(d)
    assert (o.shoff, o.shentsize, o.shnum, o.shstrndx) == (0, 0, 0, 0) and o.entry == i.entry, "the header"
    assert d[8] == (3 if f == "mod" else 2), "EI_ABIVERSION is not what most images have"
    # Two system executables have a DT_NEEDED without a needed module; ours may not.
    assert [t for t, _ in o.dyn].count(1) == [t for t, _ in o.dyn].count(0x61000045), "a DT_NEEDED without its module"
    # The first four loads are the linker's, apart from the first GOT entry.
    got = o.at(o.tag[3])
    for p, q in zip([p for p in i.ph if p[0] == 1][:4], [p for p in o.ph if p[0] == 1][:4]):
        assert p[:5] == q[:5] and p[6:] == q[6:], (f, p, q)
        assert p[5] == q[5] or (p[5], q[5]) == (0, 16), "a segment's file size changed"
        x, y = bytearray(a[p[2]:p[2] + q[5]]), bytearray(d[q[2]:q[2] + q[5]])
        if q[2] <= got < q[2] + q[5]:
            x[got - q[2]:got - q[2] + 8] = y[got - q[2]:got - q[2] + 8]
        assert x == y, f"{f}: a byte of the segment at {p[3]:#x} changed"
    assert [p[2:] for p in i.ph if p[0] in (7, 0x6474E550)] == [p[2:] for p in (o.ph[2], o.ph[5])], "TLS or the unwind header"
    assert struct.unpack_from("<I", d, o.ph[6][2] + 0x14)[0] == 0x13600007, "the SDK version"
    assert o.string(o.tag[0x61000041]) == f + ".elf" and w.encode() not in d, "a build path in the image"
    # Every relocation of the input is there, with its type and place.
    # A pointer to _DYNAMIC is the one that moves, with the dynamic array.
    place = lambda e: [p[3] for p in e.ph if p[0] == 2][0]
    r = lambda e: sorted((x[0], x[2], "_DYNAMIC" if x[2] == 8 and x[3] == place(e) else x[3])
                         for t in ((7, 8), (23, 2)) for x in e.relocs(*t))
    assert r(i) == r(o) and len(r(o)) > 3, "the relocations"
    assert (f == "exe") == any(x[2] == "_DYNAMIC" for x in r(o)), "the pointer to _DYNAMIC"
o = Image(open(f"{w}/exe.oelf", "rb").read())
libs = [(v >> 48, o.string(v & 0xFFFFFFFF)) for t, v in o.dyn if t == 0x61000049]
assert libs == [(0, "libScePosix"), (1, "libkernel"), (2, "libSceAjm"), (3, "libSceLibcInternal")], libs
need = [o.string(v) for t, v in o.dyn if t == 1]
assert need == ["libkernel.prx", "libSceAjm.native.prx", "libSceLibcInternal.prx"], need      # the file's name, which is not the module's
assert {x[2] for x in o.relocs(7, 8)} == {1, 6, 8}, "the executable has too few kinds of relocation to check"
i = Image(open(f"{w}/exe.elf", "rb").read())
assert 12 in i.tag and 13 in i.tag and (o.tag[12], o.tag[13]) == (i.tag[12], i.tag[13]), "DT_INIT and DT_FINI"
assert i.tag[27] == 8, "the executable has no constructor, so zero tags show nothing"
o = Image(open(f"{w}/mod.oelf", "rb").read())
assert {x[2] for x in o.relocs(7, 8)} == {8, 16}, "the module has no thread-local"
EOF

# --- 3. the readers ---------------------------------------------------------------------------------
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" check --db "${ORBSDK_ROOT}/nids/prospero" "${W}"/{exe,small,mod}.oelf > /dev/null \
  || die "an import is not in nids/prospero"
python3 - "${W}" <<'EOF' || die "sceelf.py"
import sys
from nid import nid
from sceelf import SceElf
w = sys.argv[1]
e, m = SceElf(w + "/exe.oelf"), SceElf(w + "/mod.oelf")
assert e.format == m.format == "ps5" and e.sdk_version == m.sdk_version == 0x13600007
assert all(s["lib"] and s["mod"] for s in e.symbols + m.symbols) and not e.exports()
got = {s["nid"]: (s["lib"], s["mod"]) for s in e.imports()}
assert got[nid("socket")] == ("libScePosix", "libkernel") and got[nid("__error")] == ("libkernel", "libkernel") \
    and got[nid("sceAjmFinalize")] == ("libSceAjm", "libSceAjm"), got
# mod_first is at address 0, where the PS4's rule would drop it.
have = {s["nid"] for s in m.exports()}
assert {nid(s) for s in ("mod_first", "mod_fn", "mod_tls", "mod_data", "mod_bss", "_init", "_fini")} <= have, have
EOF
for f in exe mod; do
  "${ELF}" dump "${W}/${f}.oelf" | sed 1d > "${W}/${f}.d1"; "${ELF}" dump "${W}/${f}.self" | sed '1d;/^  SELF/d' > "${W}/${f}.d2"
  cmp -s "${W}/${f}.d1" "${W}/${f}.d2" || die "dump reads ${f}.oelf and its SELF differently"
  grep -q '^  import  .*libkernel.*GLOBAL.*' "${W}/${f}.d1" || die "dump shows no import of ${f}"
done
(( RC )) || ok "dump and sceelf.py read them, and every import is in nids/prospero"

# --- 4. the container: what two titles that run on the console have (doc-29 section 3) -----------------
cat > "${W}/container.py" <<'EOF'
import hashlib, struct
from rules import Image

def container(d, o, paid=0x3100000000000002):
    """What the SELF d of the image o breaks, as a list of sentences."""
    bad = []
    def ck(c, m):
        if not c: bad.append(m)
    e = Image(o)
    ck(d[:12] == bytes.fromhex("4f153d1d" "00010112" "01010000"), "the first 12 bytes")
    header, meta, size, n, flags = struct.unpack_from("<HHQHH", d, 12)
    ck((n, flags, header, meta) == (12, 0x22, 0x560, 0x510), "the entry count, the flags or a header size")
    if bad:
        return bad
    ck(d[0x1A0:0x1A0 + 64 + 56 * 14] == o[:64 + 56 * 14], "the embedded headers")
    ck(struct.unpack_from("<QQQQ", d, 0x4F0) == (paid, 1, 0, 0), "the authority id, the type or a version")
    ck(d[0x510:0x530] == hashlib.sha256(o).digest(), "the digest")
    end = 0x560 + 0x510
    for k, i in enumerate((0, 1, 3, 7, 8, 11)):
        digest = struct.unpack_from("<QQQQ", d, 0x20 + 64 * k)
        data = struct.unpack_from("<QQQQ", d, 0x40 + 64 * k)
        p = e.ph[i]
        ck(digest[0] == 0x110004 + 0x200000 * k and data[0] == (i << 20) + 0x2804, f"the flags of pair {k}")
        ck(digest[2] == digest[3] == -(-p[5] // 0x4000) * 32 and not any(d[digest[1]:digest[1] + digest[2]]),
           f"the digests of pair {k}: 32 zero bytes for each 16 KB")
        ck(data[2] == data[3] == p[5] > 0 and d[data[1]:data[1] + data[2]] == o[p[2]:p[2] + p[5]], f"the bytes of segment {i}")
        ck(end <= digest[1] < end + 16 and digest[1] + digest[2] <= data[1] < digest[1] + digest[2] + 16, f"the place of pair {k}")
        end = data[1] + data[2]
    ck(size == (end + 15) & ~15, "the file size is not the end of the path, rounded up to 16")
    v = e.ph[12]
    ck(d[end:end + v[5]] == o[v[2]:v[2] + v[5]], "the library versions do not follow the path")
    ck(len(d) == max(size, end + v[5]) and not any(d[end + v[5]:]), "the end of the file")
    return bad
EOF
python3 - "${W}" "${ORBSDK_ROOT}/tools/orbis-elf.py" <<'EOF' && ok "each SELF has the entries, sizes and authority id of a title that runs, and a wrong one is noticed" || die "the SELF"
import importlib.util, struct, sys
from container import container
from rules import Image
w = sys.argv[1]
spec = importlib.util.spec_from_file_location("orbis_elf", sys.argv[2])
tool = importlib.util.module_from_spec(spec); spec.loader.exec_module(tool)
read = lambda f: open(f"{w}/{f}", "rb").read()
ends = set()
for f in ("exe", "small", "mod"):
    bad = container(read(f + ".self"), read(f + ".oelf"))
    assert not bad, (f, bad)
    ends.add(struct.unpack_from("<Q", read(f + ".self"), 0x20 + 32 * 11 + 16)[0] % 16)
assert ends - {0}, "every path ends on 16, so the rounding was not seen"

# Our segment 0x6fffff01 is empty, so its rule needs an image with some bytes there: fewer than the rounding
# adds, and more. dump's reader has to find them again.
o = read("exe.oelf")
for extra in (b"\1\2\3", bytes(range(1, 60))):
    x = bytearray(o + extra)
    struct.pack_into("<QQQQ", x, 64 + 56 * 12 + 8, len(o), 0, 0, len(extra))
    d = tool.make_self(bytes(x), 0x3100000000000002)
    bad = container(d, bytes(x))
    assert not bad, (len(extra), bad)
    assert container(d.replace(extra, bytes(len(extra))), bytes(x)), "lost library versions are not noticed"
    open(w + "/versions.self", "wb").write(d)
    img, c = tool.load_image(w + "/versions.self")
    assert c["consistent"] and img[len(o):len(o) + len(extra)] == extra

# The controls: the container as it was before, and one wrong field at a time.
d = read("exe.self")
size, = struct.unpack_from("<Q", d, 0x10)
path = struct.unpack_from("<Q", d, 0x20 + 32 * 11 + 8)[0]
for what, at, new in (("the PS4's authority id", 0x4F0, struct.pack("<Q", 0x3800000000000011)),
                      ("ten entries", 0x18, b"\x0a"), ("the other magic", 0, bytes.fromhex("5414f5ee")),
                      ("the unrounded file size", 0x10, struct.pack("<Q", path + struct.unpack_from("<Q", d, 0x190)[0])),
                      ("a file size with one block more", 0x10, struct.pack("<Q", size + 16)),
                      ("the path's segment number", 0x20 + 32 * 11, struct.pack("<Q", (12 << 20) + 0x2804)),
                      ("a digest's flags", 0x20 + 32 * 10, struct.pack("<Q", 0x910004)),
                      ("a digest that is not zero", struct.unpack_from("<Q", d, 0x20 + 32 * 10 + 8)[0], b"\1"),
                      ("a byte of the path", path + 12, b"X")):
    x = bytearray(d); x[at:at + len(new)] = new
    assert x != d and container(bytes(x), o), f"{what} is not noticed"
EOF

# --- 5. an executable's own library, and a module that imports from it ---------------------------------
"${ELF}" build "${W}/exe.elf" --oelf "${W}/host.oelf" --eboot "${W}/host.self" --export probe_exported --module-name host \
    --lib-name libhost --sdk-version 0x12000000 --emit-import-db "${W}/db" > /dev/null &&
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${W}/db" --out "${W}" --llvm-bin "${ORBSDK_LLVM_BIN}" > /dev/null &&
"${LINK[@]}" "${MODULE[@]}" "${W}/mod2.o" "${LIB}/crtlib.o" "${W}/libhost.so" -o "${W}/mod2.elf" 2>/dev/null &&
"${ELF}" build "${W}/mod2.elf" --oelf "${W}/mod2.oelf" --prx "${W}/mod2.self" --nids "${ORBSDK_ROOT}/nids/prospero" --nids "${W}/db" > /dev/null &&
python3 - "${W}" <<'EOF' && ok "an executable exports a library, at any SDK version, and a module imports from it" || die "the export library"
import sys
from nid import nid
from rules import rules
from sceelf import SceElf
w = sys.argv[1]
for f in ("host", "mod2"):
    bad = rules(open(f"{w}/{f}.oelf", "rb").read(), {nid("probe_exported"): "probe_exported"})
    assert not bad, (f, bad)
h, m = SceElf(w + "/host.oelf"), SceElf(w + "/mod2.oelf")
assert h.sdk_version == 0x12000000 and list(h.export_libs) == [4] and [s["nid"] for s in h.exports()] == [nid("probe_exported")]
assert [(s["nid"], s["lib"], s["mod"]) for s in m.imports()] == [(nid("probe_exported"), "libhost", "host")]
EOF

# --- 6. the controls --------------------------------------------------------------------------------
python3 - "${W}" <<'EOF' && ok "an image with a wrong tag, id, hash, segment or GOT entry breaks a rule" || die "a broken image keeps every rule"
import struct, sys
from rules import Image, rules
d = open(sys.argv[1] + "/mod.oelf", "rb").read()
e = Image(d)
assert not rules(d, {})
assert 12 in e.tag and 13 in e.tag
dyn = e.ph[10][2]
def broken(what, at, new):
    x = bytearray(d); x[at:at + len(new)] = new
    assert x != d, what
    try: bad = rules(bytes(x), {})
    except Exception as err: bad = [err]
    assert bad, f"{what} is not noticed"
for i, (t, v) in enumerate(e.dyn):
    # The PS4's number for the same thing, and for the rest the next number up.
    ps4 = {0x61000041: 0x61000009, 0x61000043: 0x6100000D, 0x61000045: 0x6100000F, 0x61000047: 0x61000013, 0x61000049: 0x61000015}
    broken(f"tag {t:#x}", dyn + 16 * i, struct.pack("<Q", ps4.get(t, t + 1)))
lib = [i for i, (t, _) in enumerate(e.dyn) if t == 0x61000047][0]
broken("the PS4's id 0 for an export library", dyn + 16 * lib + 14, b"\0\0")
broken("a bucket", e.at(e.tag[4]) + 8, bytes(4 * len(e.symbols())))
broken("the PS4's flags on the code", 64 + 4, b"\5")
broken("PT_SCE_RELRO", 64 + 56 * 4, struct.pack("<I", 0x61000010))
broken("the first GOT entry", e.at(e.tag[3]), bytes(8))
broken("EI_OSABI", 7, b"\0")
EOF
refuse() { # refuse <what> <text of the message> <arguments>...
  local out what="$1" text="$2"; shift 2
  out="$("${ELF}" build "$@" --oelf "${W}/no.oelf" --eboot "${W}/no.self" 2>&1)" && die "${what} is accepted"
  [[ ${out} == *"${text}"* && ! -e ${W}/no.oelf ]] || die "${what}: ${out}"
}
"${LLD}" -shared -m elf_x86_64 -soname libNowhere.so "${W}/stub.o" -o "${W}/libNowhere.so" &&
"${LLD}" -shared -m elf_x86_64 -soname libSceAjm.so "${W}/stub.o" -o "${W}/fakeAjm.so" &&
"${LINK[@]}" -pie "${W}/nowhere.o" "${LIB}"/{crt1.o,libkernel.so,libSceLibcInternal.so} "${W}/libNowhere.so" -o "${W}/lib.elf" &&
"${LINK[@]}" -pie "${W}/nowhere.o" "${LIB}"/{crt1.o,libkernel.so,libSceLibcInternal.so} "${W}/fakeAjm.so" -o "${W}/sym.elf" || die "the controls do not link"
refuse "a library no database has" "names library libNowhere" "${W}/lib.elf"
refuse "a symbol no database has" "in no library of the NID database: orbsdk_nowhere" "${W}/sym.elf"
refuse "the PS4's writer on a PS5 link" "expected exactly one PT_INTERP" --target orbis "${W}/exe.elf"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --rename-section .data.sce_process_param=.data.other "${W}/exe.elf" "${W}/noparam.elf"
refuse "an image without parameters" "not linked with orbsdk's crt" "${W}/noparam.elf"
(( RC )) || ok "an import that no database places, a wrong target and missing parameters are refused"

# --- 7. the same rules on system images ----------------------------------------------------------------
if [[ -n ${DUMP} ]]; then
  python3 - "${DUMP}" "${ORBSDK_ROOT}/nids/prospero" "${ORBSDK_ROOT}/tools/orbis-elf.py" <<'EOF' && ok "every executable under 6 MB in ${DUMP##*/} keeps the rules, and dump reads system images" || die "the rules on system images"
import collections, os, subprocess, sys
import db
from rules import Image, rules
names = {s["nid"]: s["name"] for m in db.read_all(sys.argv[2]).values() for l in m["libraries"] for s in l["symbols"]}
n, broken, some = collections.Counter(), collections.Counter(), {}
for r, _, fs in os.walk(sys.argv[1]):
    for f in sorted(fs):
        p = os.path.join(r, f)
        if os.path.getsize(p) > 6 << 20: continue
        d = open(p, "rb").read()
        if d[:4] != b"\x7fELF" or any(q[0] == 0x61000000 for q in Image(d).ph): continue
        kind = "executable" if Image(d).type == 0xFE10 else "module"
        n[kind] += 1
        bad = rules(d, names)
        if bad: broken[kind] += 1
        else: some.setdefault(kind, p)
        for b in bad: broken[f"{kind}: {b}"] += 1
print("        ", dict(n), "and these do not:", dict(broken))
assert n["executable"] and not broken["executable"] and broken["module"] < n["module"] // 10
for p in some.values():
    out = subprocess.run([sys.executable, sys.argv[3], "dump", p], capture_output=True, text=True, check=True).stdout
    assert "format      ps5" in out and "\n  import  " in out, p
EOF
else
  printf 'note     no --dump, so the rules were applied to our own images only\n'
fi
(( RC == 0 )) && printf 'PASS    prospero-elf\n'
exit "${RC}"

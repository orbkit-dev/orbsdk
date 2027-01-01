#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The module reader reads both consoles' formats, the committed databases agree with themselves, and the
# PS5's import stubs answer for everything the runtime takes from libkernel. ORB-97, doc-30.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/nids/check.sh [--dump <dir>]
#
# --dump  also read every module of a decrypted firmware; each has to be read whole
set -uo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
DUMP=""
while [[ $# -gt 0 ]]; do
  case "$1" in --dump) shift; DUMP="${1:?}" ;; *) sed -n '9,11p' "$0" >&2; exit 2 ;; esac; shift
done
RC=0
die() { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()  { printf 'ok       %s\n' "$*"; }
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="${ORBSDK_ROOT}/tools/nids"

# 1. One module written in each format reads the same. The images are made here, so that no Sony file is
# needed; the tag numbers are spelled out again on purpose, or a wrong one in the reader would agree.
python3 - "${W}" <<'EOF' && ok "a module in either format reads the same, and a wrong tag does not" || die "the reader"
import struct, sys
from sceelf import SceElf
def image(path, ps5, program=False, export_tag=None):
    strs = b"\0libtest.prx\0libtest\0libkernel\0"
    at = lambda s: strs.index(b"\0" + s + b"\0") + 1
    names = [b"AAAAAAAAAAA#A#A", b"BBBBBBBBBBB#B#B"]          # exported by library 0, imported from library 1
    offs = []
    for n in names:
        offs.append(len(strs)); strs += n + b"\0"
    syms = bytes(24) + struct.pack("<IBBHQQ", offs[0], 0x12, 0, 7, 0x40, 9) + struct.pack("<IBBHQQ", offs[1], 0x12, 0, 0, 0, 0)
    T = dict(strtab=5, strsz=10, symtab=6, module=0x61000043, needed=0x61000045, exp=0x61000047, imp=0x61000049) if ps5 else \
        dict(strtab=0x61000035, strsz=0x61000037, symtab=0x61000039, module=0x6100000D, needed=0x6100000F, exp=0x61000013, imp=0x61000015)
    data, vaddr = 0x400, 0x90400 if ps5 else 0                # a table's tag value: an address, or an offset
    table = strs + bytes(-len(strs) % 8) + syms
    symat = len(table) - len(syms)
    tags = [(14, at(b"libtest.prx")), (T["strtab"], vaddr), (T["strsz"], len(strs)), (T["symtab"], vaddr + symat),
            (0x6100003F, len(syms)), (T["module"], 0x0102 << 32 | at(b"libtest")),
            (T["needed"], 1 << 48 | 0x0101 << 32 | at(b"libkernel")),
            (export_tag or T["exp"], 1 << 32 | at(b"libtest")), (T["imp"], 1 << 48 | 1 << 32 | at(b"libkernel")), (0, 0)]
    dyn = b"".join(struct.pack("<QQ", *x) for x in tags)
    param = struct.pack("<QIIIIQ", 0x20, 1, 2, 0xAAAA0001, 0x13600007, 0)
    ph = lambda t, off, va, sz: struct.pack("<IIQQQQQQ", t, 0, off, va, va, sz, sz, 8)
    phs = [ph(2, 0x300, 0, len(dyn)), ph(0x61000001 if program else 0x61000002, 0x200, 0, len(param)),
           ph(1 if ps5 else 0x61000000, data, 0x90400 if ps5 else 0, len(table))]
    h = b"\x7fELF" + bytes([2, 1, 1, 9]) + bytes(8) + struct.pack("<HHIQQQIHHHHHH", 0xFE18, 62, 1, 0, 64, 0, 0, 64, 56, len(phs), 0, 0, 0)
    d = bytearray(data + len(table))
    for o, b in ((0, h), (64, b"".join(phs)), (0x200, param), (0x300, dyn), (data, table)):
        d[o:o + len(b)] = b
    open(path, "wb").write(d)
    return SceElf(path)
w = sys.argv[1]
a, b = image(w + "/4", False), image(w + "/5", True)
assert (a.format, b.format) == ("ps4", "ps5"), (a.format, b.format)
for k in ("module", "needed_modules", "export_libs", "import_libs", "symbols", "soname"):
    assert getattr(a, k) == getattr(b, k), (k, getattr(a, k), getattr(b, k))
assert b.module["name"] == "libtest" and b.exports()[0]["lib"] == "libtest" and b.imports()[0]["mod"] == "libkernel"
for program in (False, True):
    assert image(w + "/6", True, program).sdk_version == 0x13600007, "the PS5's SDK version is at +0x14"
    assert image(w + "/7", False, program).sdk_version == 0xAAAA0001, "the PS4's is at +0x10"
assert image(w + "/8", True, export_tag=0x61000013).exports()[0]["lib"] is None, "a PS4 tag was accepted in a PS5 image"
EOF

# 2. The committed databases: every NID is its name's, and no library is in two modules.
for d in nids nids/prospero; do
  python3 - "${ORBSDK_ROOT}/${d}" <<'EOF' && ok "${d}: every NID is its name's, and every prototype is from orbabi or the C library" || die "${d}"
import sys, db
from nid import nid
libs, n = {}, 0
for m, mod in db.read_all(sys.argv[1]).items():
    for lib in mod["libraries"]:
        assert lib["library"] not in libs, f"{lib['library']} is in {libs[lib['library']]} and {m}"
        libs[lib["library"]] = m
        assert lib["named"] == len(lib["symbols"]) <= lib["exported"], (m, lib["library"])
        for s in lib["symbols"]:
            n += 1
            assert nid(s["name"]) == s["nid"], s
            # Sony's prototypes are orbabi's, the C library's are the sysroot's; doc-18, decision-32.
            at = s.get("args_from", [])
            for src in at if isinstance(at, list) else [at]:
                assert src.startswith("orbabi:") or src.startswith("sysroot:") and not src.startswith(("sysroot:orbis/", "sysroot:prospero/")), s
assert n > 30000, f"only {n} symbols"
EOF
done

# Both databases are from the pinned orbabi.
for d in "${ORBSDK_ROOT}/nids" "${ORBSDK_ROOT}/nids/prospero"; do
  other="$(grep -L "orbabi@${ORBSDK_ORBABI_COMMIT:0:7};" "${d}"/*.yaml | head -1)"
  [[ -z ${other} ]] && ok "${d##*/}: made with the pinned orbabi" || die "${other##*/} is from another orbabi; generate ${d##*/} again with tools/orbis-nids-bootstrap.sh"
done

# The names are the pinned orbabi's (decision-34): each is in the database, and none under another name. Two
# lists are of files no program of that console loads; doc-30.
for t in orbis prospero; do
  d="${ORBSDK_ROOT}/nids"; [[ ${t} == orbis ]] || d+="/${t}"
  inc="${ORBSDK_ORBABI}/include/${t}"
  [[ -d ${inc} ]] || { printf 'INCOMPLETE  no pinned orbabi; run scripts/fetch-orbabi.sh\n' >&2; exit 4; }
  python3 - "${d}" "${inc}" <<'EOF' && ok "${d##*/}: has every name of the pinned orbabi" || die "${d}: generate it again with tools/orbis-nids-bootstrap.sh"
import glob, os, re, sys, db
have = {s["nid"]: s["name"] for mod in db.read_all(sys.argv[1]).values() for lib in mod["libraries"] for s in lib["symbols"]}
n = 0
for p in glob.glob(sys.argv[2] + "/*.names.h"):
    lib = os.path.basename(p)[:-len(".names.h")]
    for name, k in re.findall(r'^#define (?:ORBIS|PROSPERO)_NID_(\S+)\s+"([^"]{11})"', open(p, encoding="utf-8").read(), re.M):
        n += 1
        assert have.get(k, name) == name, (lib, k, name, have[k])
        assert k in have or lib in ("libkernel_sys", "libSceSaveData"), (lib, k, name)
assert n > 4000, f"only {n} names"
EOF
done

# 3. What the runtime takes from the PS4's libkernel, the PS5's stub has too. The archives are the PS4's
# until the PS5's are built (ORB-100); the source they come from is the same.
LIB="$(ORBSDK_TARGET=orbis bash -c '. "$0/scripts/env.sh" && printf %s "${ORBSDK_SYSROOT}"' "${ORBSDK_ROOT}")/usr/lib"
if [[ ! -s ${LIB}/libc.a || ! -s ${LIB}/liborbis.a ]]; then
  (( RC )) && exit 1
  printf 'INCOMPLETE  no runtime in %s; run scripts/build-sdk.sh\n' "${LIB}" >&2; exit 4
fi
NM="${ORBSDK_LLVM_BIN}/llvm-nm"
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${ORBSDK_ROOT}/nids/prospero" --out "${W}/stubs" \
  --llvm-bin "${ORBSDK_LLVM_BIN}" --library libkernel --library libScePosix >/dev/null || die "the stubs do not build"
A=("${LIB}"/{libc,libm,libstdthreads,libc++,libc++abi,libunwind,liborbis,libclang_rt.builtins-x86_64}.a)
"${NM}" -u "${A[@]}" 2>/dev/null | awk '$1 ~ /^[Uw]$/ {print $2}' | LC_ALL=C sort -u > "${W}/undefined"
"${NM}" --defined-only "${A[@]}" 2>/dev/null | awk 'NF==3 {print $3}' | LC_ALL=C sort -u > "${W}/defined"
exports() { "${NM}" -D --defined-only "$@" 2>/dev/null | awk 'NF==3 {print $3}' | LC_ALL=C sort -u; }
exports "${LIB}/libkernel.so" "${LIB}/libScePosix.so" > "${W}/ps4"
exports "${W}/stubs/libkernel.so" "${W}/stubs/libScePosix.so" > "${W}/ps5"
LC_ALL=C comm -23 "${W}/undefined" "${W}/defined" | LC_ALL=C comm -12 - "${W}/ps4" > "${W}/need"
n="$(wc -l < "${W}/need" | tr -d ' ')"
(( n > 150 )) || die "the runtime takes only ${n} names from libkernel, so this checked nothing"
miss="$(LC_ALL=C comm -23 "${W}/need" "${W}/ps5" | tr '\n' ' ')"
[[ -z ${miss} ]] || die "the PS5's libkernel stub lacks: ${miss}"
# The control: a stub without one of those names has to be noticed.
one="$(sed -n 1p "${W}/need")"
[[ $(grep -vxF "${one}" "${W}/ps5" | LC_ALL=C comm -23 "${W}/need" -) == "${one}" ]] || die "a missing ${one} is not noticed"
(( RC )) || ok "the PS5's stubs have all ${n} names the runtime takes from libkernel"

# 4. A real firmware, where one is at hand.
if [[ -n ${DUMP} ]]; then
  python3 - "${DUMP}" <<'EOF' && ok "every module of ${DUMP##*/} is read whole" || die "the dump"
import collections, os, sys
from sceelf import SceElf
n = collections.Counter()
for d, _, fs in os.walk(sys.argv[1]):
    for f in fs:
        p = os.path.join(d, f)
        with open(p, "rb") as h:
            if h.read(4) != b"\x7fELF":
                continue
        e = SceElf(p)
        n[e.format] += 1
        assert all(s["lib"] and s["mod"] for s in e.symbols), f"{p}: a symbol of no library or module"
print("        ", dict(n))
assert n
EOF
else
  printf 'note     no --dump, so only made-up modules were read\n'
fi
(( RC == 0 )) && printf 'PASS    nids\n'
exit "${RC}"

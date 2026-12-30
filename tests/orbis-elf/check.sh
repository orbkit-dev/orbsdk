#!/usr/bin/env bash
# orbis-elf on the host: every property doc-22 measured off the four console-verified images,
# asserted on images built here, plus a byte comparison against the tool it replaces while that tool
# is still in the tree. ORB-26.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
#
# Why this file is longer than the tool deserves: a console run costs the user's time, and an oelf is
# a container where one wrong offset produces an image that loads and then fails somewhere else. Each
# check that can pass is also shown to fail — the parameter block, an --export of a symbol nothing
# defines, and an ET_EXEC input — because a structural assertion nobody has seen fail is an
# assertion nobody has read. (The .gp4 section has positive assertions only; it has no control.)
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

ELFTOOL="${ORBSDK_ROOT}/tools/orbis-elf.py"
[[ -f ${ELFTOOL} ]] || incomplete "no ${ELFTOOL}"
[[ -x ${ORBSDK_BIN}/orbis-clang ]] || incomplete "no orbis-clang; run scripts/build-sysroot.sh"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"

W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
ELF() { python3 "${ELFTOOL}" "$@"; }

# --- 1. the two images every check below reads ----------------------------------------------------
# An executable and a module, each importing something real so the import tables are not empty, and
# each defining a symbol an explicit export list can name.
cat > "${W}/exe.c" <<'EOF'
#include <stdio.h>
#include <unistd.h>
char bss_pad[1234];
int orbsdk_check_exported(void) { return 7; }
int main(void) { printf("%p %d\n", (void *)bss_pad, (int)getpid()); return 0; }
EOF
cat > "${W}/mod.c" <<'EOF'
#include <unistd.h>
char mod_bss[4321];
int orbsdk_module_exported(void) { return (int)getpid() + mod_bss[0]; }
EOF
"${ORBSDK_BIN}/orbis-clang" -O1 "${W}/exe.c" -o "${W}/exe.elf" || die "the test executable does not link"
"${ORBSDK_BIN}/orbis-clang" -shared -O1 "${W}/mod.c" -o "${W}/mod.elf" 2>&1 \
  | grep -v 'entry symbol _start' || true
[[ -s ${W}/mod.elf ]] || die "the test module does not link"

ELF build "${W}/exe.elf" --oelf "${W}/exe.oelf" --eboot "${W}/eboot.bin" >/dev/null \
  || die "orbis-elf build --eboot failed"
ELF build "${W}/mod.elf" --oelf "${W}/mod.oelf" --prx "${W}/mod.prx" >/dev/null \
  || die "orbis-elf build --prx failed"
printf 'ok       an executable and a module become an .oelf and a SELF\n'

# --- 2. the shapes doc-22 measured ----------------------------------------------------------------
python3 - "${W}" <<'PY' || die "the .oelf does not have the shape doc-22 measured"
import struct, sys
W = sys.argv[1]
PT = {1: "LOAD", 2: "DYNAMIC", 3: "INTERP", 7: "TLS", 0x6474E550: "EH_FRAME",
      0x6474E551: "GNU_STACK", 0x6474E552: "GNU_RELRO", 0x61000000: "DYNLIBDATA",
      0x61000001: "PROCPARAM", 0x61000002: "MODULEPARAM", 0x61000010: "SCE_RELRO"}
bad = []


def phdrs(d):
    phoff, = struct.unpack_from("<Q", d, 0x20)
    pes, pn = struct.unpack_from("<HH", d, 0x36)
    return [struct.unpack_from("<IIQQQQQQ", d, phoff + i * pes) for i in range(pn)]


def sections(d):
    shoff, = struct.unpack_from("<Q", d, 0x28)
    ses, sn, sx = struct.unpack_from("<HHH", d, 0x3A)
    raw = [struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * ses) for i in range(sn)]
    base = raw[sx][4]
    return {d[base + r[0]:d.index(b"\0", base + r[0])].decode(): r for r in raw}


def tags(d, p):
    out = []
    for i in range(p[5] // 16):
        t, v = struct.unpack_from("<QQ", d, p[2] + i * 16)
        if t == 0:
            break
        out.append((t, v))
    return out


for kind, elf, oelf, want_type in (("executable", "exe.elf", "exe.oelf", 0xFE10),
                                   ("module", "mod.elf", "mod.oelf", 0xFE18)):
    i = open(f"{W}/{elf}", "rb").read()
    o = open(f"{W}/{oelf}", "rb").read()
    def ck(cond, msg):
        if not cond:
            bad.append(f"{kind}: {msg}")

    # the header
    ck(o[7] == 9, f"EI_OSABI is {o[7]}, not 9")
    ck(struct.unpack_from("<H", o, 16)[0] == want_type, "e_type is not the SCE type")
    ck(o[0x18:0x20] == i[0x18:0x20], "the entry point moved")
    ck(o[0x28:0x30] == i[0x28:0x30], "e_shoff moved; the section table must be carried over")
    ck(o[:7] == i[:7] and o[8:16] == i[8:16], "e_ident changed beyond EI_OSABI")

    ph = {PT.get(p[0], hex(p[0])): p for p in phdrs(o)}
    ck("GNU_STACK" not in ph, "PT_GNU_STACK survived")
    ck("GNU_RELRO" not in ph and "SCE_RELRO" in ph, "PT_GNU_RELRO did not become PT_SCE_RELRO")
    ck(("PROCPARAM" in ph) == (kind == "executable"), "the wrong parameter segment")
    ck(("MODULEPARAM" in ph) == (kind == "module"), "the wrong parameter segment")
    loads = [p for p in phdrs(o) if p[0] == 1]
    ck(len(loads) == 2, f"{len(loads)} PT_LOAD segments, expected 2 with PT_SCE_RELRO between them")

    # PT_SCE_RELRO ends on the page after DT_PLTGOT, and the data segment starts there
    din = [p for p in phdrs(i) if p[0] == 2][0]
    pltgot = dict(tags(i, din))[3]
    relro = ph["SCE_RELRO"]
    ck(relro[3] + relro[5] == (pltgot & ~0x3FFF) + 0x4000,
       f"PT_SCE_RELRO ends at 0x{relro[3] + relro[5]:x}, not on the page after DT_PLTGOT 0x{pltgot:x}")
    ck(loads[1][3] == relro[3] + relro[5], "the data segment does not start where PT_SCE_RELRO ends")
    ck(loads[0][5] == loads[0][6] == (loads[0][5] + 0x3FFF) & ~0x3FFF,
       "the first PT_LOAD is not rounded up to the page")

    # memsz = filesz + align(.bss, 16)
    bss = sections(i)[".bss"][5]
    ck(loads[1][6] == loads[1][5] + ((bss + 15) & ~15),
       f"the data segment's memsz 0x{loads[1][6]:x} is not filesz + align(.bss, 16)")

    # PT_SCE_DYNLIBDATA: file-only, appended, and every byte accounted for
    dl = ph["DYNLIBDATA"]
    ck(dl[3] == 0 and dl[4] == 0 and dl[6] == 0, "PT_SCE_DYNLIBDATA is not file-only")
    ck(dl[2] == len(i), "PT_SCE_DYNLIBDATA does not begin at the input's end")
    ck(dl[2] + dl[5] == len(o), "PT_SCE_DYNLIBDATA does not run to the end of the file")

    dyn = ph["DYNAMIC"]
    ck(dyn[2] == dyn[3] == dyn[4], "PT_DYNAMIC's vaddr is not its offset")
    ck(dl[2] <= dyn[2] < dl[2] + dl[5], "PT_DYNAMIC is not inside PT_SCE_DYNLIBDATA")
    t = dict(tags(o, dyn))
    regions = [("strtab", t[0x61000035], t[0x61000037]), ("symtab", t[0x61000039], t[0x6100003F]),
               ("jmprel", t[0x61000029], t[0x6100002D]), ("rela", t[0x6100002F], t[0x61000031]),
               ("hash", t[0x61000025], t[0x6100003D])]
    ck(regions[0][1] == 0x18, "the string table does not start at 0x18, after a 24-byte brand")
    cur = 0x18
    for name, off, size in regions:
        ck(off >= cur, f"{name} at 0x{off:x} overlaps what precedes it")
        ck(off - cur < 8, f"0x{off - cur:x} bytes of slack before {name}")
        cur = off + size
    ck(dyn[2] - dl[2] >= cur and dyn[2] - dl[2] - cur < 16,
       "PT_DYNAMIC does not follow the hash table")
    ck(dyn[2] - dl[2] + dyn[5] == dl[5], "PT_SCE_DYNLIBDATA does not end with PT_DYNAMIC")

    # the offset tags are offsets into the blob; DT_SCE_PLTGOT alone is a virtual address
    ck(t[0x61000027] == pltgot, "DT_SCE_PLTGOT is not the input's DT_PLTGOT")
    ck(t[0x6100002B] == dict(tags(i, din))[20], "DT_SCE_PLTREL is not the input's DT_PLTREL")
    ck(t[0x6100002D] == dict(tags(i, din))[2], "DT_SCE_PLTRELSZ is not the input's DT_PLTRELSZ")
    ck(t[0x61000031] == dict(tags(i, din))[8], "DT_SCE_RELASZ is not the input's DT_RELASZ")
    ck(t[0x6100003B] == 24 and t[0x61000033] == 24, "SYMENT or RELAENT is not 24")
    # the relocations at JMPREL are JUMP_SLOT and at RELA are RELATIVE, which is how doc-22 told the
    # two tags apart in the first place
    for name, off, size, rtype in (("jmprel", t[0x61000029], t[0x6100002D], 7),
                                   ("rela", t[0x6100002F], t[0x61000031], 8)):
        types = {struct.unpack_from("<Q", o, dl[2] + off + k * 24 + 8)[0] & 0xFFFFFFFF
                 for k in range(size // 24)}
        ck(types <= {rtype} or (name == "rela" and rtype in types),
           f"{name} holds relocation types {sorted(types)}")

    # the hash table, degenerate exactly as measured
    nsym = t[0x6100003F] // 24
    h = dl[2] + t[0x61000025]
    nb, nc = struct.unpack_from("<II", o, h)
    ck((nb, nc) == (1, nsym), f"the hash table is {nb} buckets over {nc} symbols, not 1 over {nsym}")
    ck(t[0x6100003D] == 8 + 4 * (nb + nc), "DT_SCE_HASHSZ does not match the table")
    words = struct.unpack_from(f"<{nb + nc}I", o, h + 8)
    ck(words == (1, 0) + tuple(range(2, nsym)) + (0,), "the hash chain is not the linear one")

    # every symbol THAT CARRIES A NID is <nid>#<lib>#<mod>, 11 + 1 + n + 1 + n characters. Indices 0
    # and 1 have empty names, and a module deliberately carries plain module_start/module_stop, so
    # the loop below counts only names containing '#'.
    sb = dl[2] + t[0x61000035]
    named = 0
    for k in range(nsym):
        nm, info, other, shndx, val, size = struct.unpack_from("<IBBHQQ", o, dl[2] + t[0x61000039] + k * 24)
        s = o[sb + nm:o.index(b"\0", sb + nm)].decode()
        if "#" in s:
            named += 1
            ck(len(s.split("#")) == 3 and len(s.split("#")[0]) == 11, f"symbol {k} is named {s!r}")
    ck(named >= 10, f"only {named} symbols carry a NID")
    if bad:
        break

print("ok       the .oelf has the shape doc-22 measured: RELRO swallows the GOT page, "
      "PT_DYNAMIC lives\n         inside PT_SCE_DYNLIBDATA, memsz is filesz + align(.bss, 16), "
      "the hash is one linear chain")
if bad:
    for b in bad:
        print("         " + b)
    sys.exit(1)
PY

# --- 3. the SELF container ------------------------------------------------------------------------
python3 - "${W}" <<'PY' || die "the SELF container is malformed"
import hashlib, struct, sys
W = sys.argv[1]
bad = []
for oelf, self_ in (("exe.oelf", "eboot.bin"), ("mod.oelf", "mod.prx")):
    o = open(f"{W}/{oelf}", "rb").read()
    d = open(f"{W}/{self_}", "rb").read()
    def ck(c, m):
        if not c:
            bad.append(f"{self_}: {m}")
    magic, ver, mode, endian, attr, keytype, hsz, msz = struct.unpack_from("<IBBBBIHH", d, 0)
    fsz, = struct.unpack_from("<Q", d, 0x10)
    ne, flags = struct.unpack_from("<HH", d, 0x18)
    ck(magic == 0x1D3D154F, f"magic 0x{magic:x}")
    ck((ver, mode, endian, attr, keytype, flags) == (0, 1, 1, 0x12, 0x101, 0x22),
       "a header field is not what the console-verified images carry")
    ck(fsz == len(d), f"file_size 0x{fsz:x} but the file is 0x{len(d):x}")
    ck(msz == 0x50 * (ne + 1) + 0x100, "meta_size does not follow the entry count")
    table = [struct.unpack_from("<QQQQ", d, 0x20 + i * 32) for i in range(ne)]
    ck(ne % 2 == 0, f"{ne} segment-table entries, which cannot be pairs")
    # the embedded ELF header and program headers are the oelf's, unchanged
    head = 0x20 + ne * 32
    phentsize, phnum = struct.unpack_from("<HH", d, head + 0x36)
    ehsize, = struct.unpack_from("<H", d, head + 0x34)
    n = ehsize + phnum * phentsize
    ck(d[head:head + n] == o[:n], "the embedded ELF header and program headers are not the oelf's")
    # The whole metadata area is zero but for one u32 0x00010000, whose only non-zero byte is its
    # third; the word sits at 0x50*num_entries + 0x30, in the last of the num_entries+1 blocks.
    meta = d[hsz:hsz + msz]
    nonzero = [k for k, b in enumerate(meta) if b]
    ck(nonzero == [0x50 * ne + 0x32],
       f"the metadata is not one word at 0x{0x50 * ne + 0x30:x}: {[hex(k) for k in nonzero]}")
    ck(table[0][1] == hsz + msz, "the first segment does not start at header_size + meta_size")
    for k in range(0, ne, 2):
        tbl, dat = table[k], table[k + 1]
        ck(tbl[0] & 0xFFFFF == 0x10004 and dat[0] & 0xFFFFF == 0x2804, "the props pair is wrong")
        ck((tbl[0] >> 20) & 0xFFF == k + 1, "a block table does not name the entry it serves")
        want = -(-dat[2] // 0x1000) * 8
        want = (want + 0x1F) & ~0x1F
        ck(tbl[2] == want, f"block table {k} is 0x{tbl[2]:x}, not 0x{want:x} for 0x{dat[2]:x} bytes")
        ck(not any(d[tbl[1]:tbl[1] + tbl[2]]), f"block table {k} is not all zero")
        pi = (dat[0] >> 20) & 0xFFF
        t, fl, off, va, pa, pf, pm, al = struct.unpack_from("<IIQQQQQQ", o,
                                                            struct.unpack_from("<Q", o, 0x20)[0] + pi * phentsize)
        ck(pf == dat[2], f"entry {k + 1} carries 0x{dat[2]:x} bytes for a 0x{pf:x}-byte segment")
        ck(d[dat[1]:dat[1] + dat[2]] == o[off:off + pf],
           f"entry {k + 1}'s bytes are not program header {pi}'s")
    x = (head + n + 15) & ~15
    paid, ptype, appver, fwver = struct.unpack_from("<QQQQ", d, x)
    ck(paid == 0x3800000000000011, f"paid 0x{paid:x} is not the default")
    ck((ptype, appver, fwver) == (1, 0, 0), "ptype, app_version or fw_version changed")
    ck(d[x + 32:x + 64] == hashlib.sha256(o).digest(), "the digest is not sha256 of the .oelf")
    ck(struct.unpack_from("<I", d, x + 64)[0] == 3, "the trailing block does not begin with 3")
    ck(hsz == x + 0x40 + 0x30, "header_size does not end at the trailing block")
if bad:
    for b in bad:
        print("         " + b)
    sys.exit(1)
print("ok       the SELF: paired entries, zero block tables of the measured size, every segment's\n"
      "         bytes are its program header's, and the digest is sha256 of the .oelf")
PY

# --- 4. dump reads its own output, and reads it back out of the SELF -------------------------------
# The reconstruction is the check: a SELF carries the program headers inline and the segment data
# behind block tables, so rebuilding the image at the offsets the headers give only works if the two
# agree. It is also how a packaged eboot can be inspected without keeping the .oelf.
python3 - "${W}" "${ELFTOOL}" <<'PY' || die "dump cannot read back what build wrote"
import importlib.util, sys
W, tool = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("orbis_elf", tool)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
for oelf, self_ in (("exe.oelf", "eboot.bin"), ("mod.oelf", "mod.prx")):
    img, container = m.load_image(f"{W}/{self_}")
    o = open(f"{W}/{oelf}", "rb").read()
    assert container, f"{self_} was not recognised as a SELF"
    for p in m.Elf(f"{W}/{oelf}").phdrs:
        if p.type in (m.PT_LOAD, m.PT_SCE_RELRO, m.PT_SCE_DYNLIBDATA):
            assert img[p.offset:p.offset + p.filesz] == o[p.offset:p.offset + p.filesz], \
                f"{self_}: the image rebuilt from the SELF differs at 0x{p.offset:x}"
print("ok       dump rebuilds the image out of the SELF and it matches the .oelf byte for byte")
PY
ELF dump --short "${W}/exe.oelf" >/dev/null || die "dump failed on an .oelf"
ELF dump "${W}/mod.prx" >/dev/null || die "dump failed on a .prx"

# --- 5. the import tables come from nids/, and orbis-nids.py agrees -------------------------------
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" check --db "${ORBSDK_ROOT}/nids" \
  "${W}/exe.oelf" "${W}/mod.oelf" >/dev/null \
  || die "an import names a library of the wrong module or a NID that library does not export"
printf 'ok       every import names a library of the right module and a NID it exports (ORB-12)\n'

# --- 6. the export library, which an executable may have too --------------------------------------
# AC6's host half. The console half — a module that binds to these exports — is a separate run.
ELF build "${W}/exe.elf" --oelf "${W}/exp.oelf" --eboot "${W}/exp.bin" \
  --export orbsdk_check_exported --export main --lib-name orbsdkcheck >/dev/null \
  || die "an executable with an explicit export list does not build"
python3 - "${W}" "${ORBSDK_ROOT}" <<'PY' || die "the export library is not what --export asked for"
import struct, subprocess, sys
W, root = sys.argv[1], sys.argv[2]
sys.path.insert(0, f"{root}/tools/nids")
from nid import nid                                                              # noqa: E402
from sceelf import SceElf                                                        # noqa: E402
e = SceElf(f"{W}/exp.oelf")
assert e.export_libs and list(e.export_libs.values())[0]["name"] == "orbsdkcheck", \
    f"no export library named orbsdkcheck: {e.export_libs}"
want = {nid("orbsdk_check_exported"), nid("main")}
got = {s["nid"] for s in e.exports()}
assert got == want, f"the published set is {got}, not {want}"
plain = SceElf(f"{W}/exe.oelf")
assert not plain.exports(), "the default executable published symbols it was not asked to"
assert not plain.export_libs, "the default executable carries an export library"
m = SceElf(f"{W}/mod.oelf")
assert m.export_libs and len(m.exports()) > 100, "the module published nothing"
print("ok       an executable publishes exactly the --export set under its own library, a module\n"
      "         still publishes everything, and an executable asked for nothing publishes nothing")
PY

# --- 7. the controls: each of the above is shown to fail -------------------------------------------
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_process_param \
  "${W}/exe.elf" "${W}/noparam.elf"
! ELF build "${W}/noparam.elf" --oelf "${W}/noparam.oelf" --eboot "${W}/noparam.bin" >/dev/null 2>&1 \
  || die "an executable without its process parameter block was accepted"
! ELF build "${W}/exe.elf" --oelf "${W}/x.oelf" --eboot "${W}/x.bin" \
    --export no_such_symbol_anywhere >/dev/null 2>&1 \
  || die "--export accepted a symbol the image does not define"
# ET_EXEC rather than a -no-pie link: orbis-clang's config file carries -pie and the sysroot's
# linker script still produces ET_DYN with -no-pie, so the only honest way to make the input the
# tool must refuse is to write that e_type into a copy.
python3 -c 'import struct,sys
d=bytearray(open(sys.argv[1],"rb").read()); struct.pack_into("<H",d,16,2)
open(sys.argv[2],"wb").write(bytes(d))' "${W}/exe.elf" "${W}/etexec.elf"
! ELF build "${W}/etexec.elf" --oelf "${W}/y.oelf" --eboot "${W}/y.bin" >/dev/null 2>&1 \
  || die "an ET_EXEC input was accepted; only a -pie link can become an ASLR image"
printf 'ok       refused: no parameter block, an --export nothing defines, an ET_EXEC input\n'

# --- 8. the .gp4: the rootdir is derived from the file list, which is the bug it replaces ----------
python3 "${ELFTOOL}" gp4 --out "${W}/pkg.gp4" --content-id IV0000-ORBS00000_00-ORBS000000000000 \
  --file eboot.bin --file sce_sys/param.sfo --file sce_module/libc.prx \
  --file assets/audio/deep/one.wav >/dev/null || die "gp4 failed"
python3 - "${W}" <<'PY' || die "the .gp4 does not declare every directory its files live in"
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1] + "/pkg.gp4").getroot()
files = [f.get("targ_path") for f in root.iter("file")]
assert files, "no files in the .gp4"


def walk(node, prefix=""):
    out = set()
    for d in node.findall("dir"):
        p = f"{prefix}{d.get('targ_name')}"
        out.add(p)
        out |= walk(d, p + "/")
    return out


dirs = walk(root.find("rootdir"))
need = {f.rsplit("/", 1)[0] for f in files if "/" in f}
need |= {"/".join(p.split("/")[:i + 1]) for p in need for i in range(len(p.split("/")))}
missing = need - dirs
assert not missing, f"the rootdir does not declare {sorted(missing)}"
assert "assets/audio/deep" in dirs, "a nested directory was flattened"
assert not (dirs - need), f"the rootdir declares directories no file needs: {sorted(dirs - need)}"
print("ok       the .gp4 declares exactly the directories its files live in, nested (doc-12)")
PY

# --- 8b. param.sfo against PkgTool.Core's frozen output; runs on its own without a build (doc-28) ---
"${ORBSDK_ROOT}/tests/orbis-elf/sfo/check.sh" || die "orbis-elf sfo"

# --- 9. the export probe: an executable publishes, a module imports, and the two agree -------------
# ORB-26 AC6's host half. The console decides whether the loader binds; the host can still decide
# whether the two sides are talking about the same symbol at all, which is the failure a console run
# would otherwise be spent discovering. Built here from its own sources rather than read out of
# tests/g1-smoke, so this check stands alone; the shipped pair is then held to the same rules below.
cat > "${W}/probe-exports.txt" <<'EOF'
# one function and one object: they bind through different relocations
orbis_probe_host_add
orbis_probe_host_datum
EOF
cat > "${W}/hostexp.c" <<'EOF'
int orbis_probe_host_datum = 0x0badf00d;
int orbis_probe_host_add(int a, int b) { return 0x5a5a00 + a + b; }
EOF
cat > "${W}/importer.c" <<'EOF'
extern int orbis_probe_host_add(int, int);
extern int orbis_probe_host_datum;
__attribute__((visibility("default"))) int probe(void)
{ return orbis_probe_host_add(40, 2) + orbis_probe_host_datum; }
EOF
"${ORBSDK_BIN}/orbis-clang" -O1 "${W}/exe.c" "${W}/hostexp.c" -o "${W}/host.elf" \
  || die "the publishing executable does not link"
ELF build "${W}/host.elf" --oelf "${W}/host.oelf" --eboot "${W}/host.bin" \
  --lib-name libprobehost --export-list "${W}/probe-exports.txt" --emit-import-db "${W}/hostdb" \
  >/dev/null || die "orbis-elf could not publish an export library from an executable"
[[ -s ${W}/hostdb/host.yaml ]] || die "--emit-import-db wrote no database"
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${W}/hostdb" --out "${W}/hoststub" \
  --llvm-bin "${ORBSDK_LLVM_BIN}" >/dev/null || die "no stub from the emitted database"
[[ -s ${W}/hoststub/libprobehost.so ]] || die "the stub is not named libprobehost.so"
"${ORBSDK_BIN}/orbis-clang" -shared -O1 "${W}/importer.c" -L"${W}/hoststub" -lprobehost \
  -o "${W}/imp.elf" 2>&1 | grep -v 'entry symbol _start' || true
[[ -s ${W}/imp.elf ]] || die "the importing module does not link against the generated stub"
ELF build "${W}/imp.elf" --oelf "${W}/imp.oelf" --prx "${W}/imp.prx" \
  --nids "${ORBSDK_ROOT}/nids" --nids "${W}/hostdb" >/dev/null \
  || die "orbis-elf could not place an import against an executable's export library"

# The rules, applied to any (publisher, importer) pair. Written out once and run on both pairs.
cat > "${W}/agree.py" <<'AGREE_PY'
"""Do an executable's export library and a module's import of it name the same symbol? Run by
tests/orbis-elf/check.sh on the pair it builds and on the pair tests/g1-smoke ships. ORB-26 AC6."""
import importlib.util
import struct
import sys

oelf_pub, oelf_imp, listfile, libname, tool, root = sys.argv[1:7]
sys.path.insert(0, root + "/tools/nids")
from nid import nid                                                              # noqa: E402
from sceelf import SceElf                                                        # noqa: E402
spec = importlib.util.spec_from_file_location("orbis_elf", tool)
oe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oe)

want = [ln.split("#")[0].strip() for ln in open(listfile)]
want = [w for w in want if w]
pub, imp = SceElf(oelf_pub), SceElf(oelf_imp)
raw_pub, raw_imp = oe.Elf(oelf_pub), oe.Elf(oelf_imp)
bad = []


def ck(c, m):
    if not c:
        bad.append(m)


# --- the publishing side --------------------------------------------------------------------------
ck(raw_pub.dynval(oe.DT_SCE_EXPORT_LIB) is not None, "the publisher has no DT_SCE_EXPORT_LIB")
attr = raw_pub.dynval(oe.DT_SCE_EXPORT_LIB_ATTR)
ck(attr is not None and (attr >> 48) == 0 and (attr & 0xFFFFFFFF) == 0x1,
   f"DT_SCE_EXPORT_LIB_ATTR is {attr if attr is None else hex(attr)}, not id 0 attr 0x1")
ck([v["name"] for v in pub.export_libs.values()] == [libname],
   f"the export library is {[v['name'] for v in pub.export_libs.values()]}, not [{libname}]")
# Exactly the list and nothing else. The "nothing else" half is the point: an executable published
# nothing at all before ORB-26, and the way to get that wrong now is to publish all of .symtab.
ck({s["nid"] for s in pub.exports()} == {nid(w) for w in want},
   f"the published set is {sorted(s['nid'] for s in pub.exports())}, not the list's "
   f"{sorted(nid(w) for w in want)}")
for s in pub.exports():
    ck(s["lib"] == libname and s["mod"] == pub.module["name"],
       f"export {s['nid']} is published as {s['mod']}/{s['lib']}, not {pub.module['name']}/{libname}")

# --- the importing side, against the same names ---------------------------------------------------
# ⚠ Names, never the ids in the #lib#mod suffix. Those are per-image indices: the publisher writes
# #A#A because its own library and module are 0, and the importer writes #B#B because the same library
# is its first import. Comparing the suffixes would fail a pair that is perfectly correct.
mine = {s["nid"]: s for s in imp.imports() if s["lib"] == libname}
ck(set(mine) == {nid(w) for w in want},
   f"the importer's imports from {libname} are {sorted(mine)}, not {sorted(nid(w) for w in want)}")
for w in want:
    s = mine.get(nid(w))
    if s is None:
        continue
    ck(s["mod"] == pub.module["name"],
       f"{w} is imported from module {s['mod']}, but the publisher's module is {pub.module['name']}")
    ck(not s["defined"], f"{w} is not an undefined symbol in the importer")

# --- the importer names the publisher as a module it needs ----------------------------------------
ck(pub.module["name"] + ".prx" in imp.needed,
   f"DT_NEEDED is {imp.needed}, which does not name {pub.module['name']}.prx")
ck(pub.module["name"] in [v["name"] for v in imp.needed_modules.values()],
   f"DT_SCE_NEEDED_MODULE is {[v['name'] for v in imp.needed_modules.values()]}, which does not "
   f"name {pub.module['name']}")

# --- both relocation paths are actually exercised --------------------------------------------------
# The reason for publishing two symbols rather than one: a call is patched through the PLT and a data
# read through the GOT, so a probe with only a function would leave R_X86_64_GLOB_DAT untested and the
# console run would answer half the question.
blob = raw_imp.one(oe.PT_SCE_DYNLIBDATA, "PT_SCE_DYNLIBDATA").offset
symoff = blob + raw_imp.dynval(oe.DT_SCE_SYMTAB)
stroff = blob + raw_imp.dynval(oe.DT_SCE_STRTAB)
by_nid = {nid(w): w for w in want}
kinds = {}
for base, size in ((raw_imp.dynval(oe.DT_SCE_JMPREL), raw_imp.dynval(oe.DT_SCE_PLTRELSZ)),
                   (raw_imp.dynval(oe.DT_SCE_RELA), raw_imp.dynval(oe.DT_SCE_RELASZ))):
    for k in range(size // 24):
        r_off, r_info, r_add = struct.unpack_from("<QQq", raw_imp.data, blob + base + k * 24)
        si = r_info >> 32
        if not si:
            continue
        n, = struct.unpack_from("<I", raw_imp.data, symoff + si * 24)
        nm = raw_imp.cstr(stroff + n).split("#")[0]
        if nm in by_nid:
            kinds[by_nid[nm]] = r_info & 0xFFFFFFFF
ck(kinds.get("orbis_probe_host_add") == 7,
   f"the imported function is reached by relocation type {kinds.get('orbis_probe_host_add')}, not "
   f"7 R_X86_64_JUMP_SLOT")
ck(kinds.get("orbis_probe_host_datum") == 6,
   f"the imported object is reached by relocation type {kinds.get('orbis_probe_host_datum')}, not "
   f"6 R_X86_64_GLOB_DAT")

if bad:
    for b in bad:
        print("         " + b)
    sys.exit(1)
print(f"         {len(want)} symbols, NIDs {' '.join(sorted(nid(w) for w in want))}, library "
      f"{libname}, module {pub.module['name']}")
AGREE_PY
python3 "${W}/agree.py" "${W}/host.oelf" "${W}/imp.oelf" "${W}/probe-exports.txt" libprobehost \
  "${ELFTOOL}" "${ORBSDK_ROOT}" || die "the two sides of the export probe do not agree"
printf 'ok       an executable publishes an export library and a module imports it: same NIDs, same\n'
printf '         library and module names, JUMP_SLOT for the function and GLOB_DAT for the object\n'

# The pair that will actually go to the console, held to the same rules. Skipped rather than failed
# when tests/g1-smoke has not been built, because this check must not need it.
G1="${ORBSDK_ROOT}/tests/g1-smoke/build"
if [[ -s ${G1}/g1smoke.oelf && -s ${G1}/g1probe.oelf ]]; then
  python3 "${W}/agree.py" "${G1}/g1smoke.oelf" "${G1}/g1probe.oelf" \
    "${ORBSDK_ROOT}/tests/g1-smoke/eboot-exports.txt" libg1smokehost "${ELFTOOL}" "${ORBSDK_ROOT}" \
    || die "tests/g1-smoke's eboot and g1probe.prx do not agree; that build must not reach a console"
  printf 'ok       and so do tests/g1-smoke eboot.bin and g1probe.prx, the pair the console gets\n'
else
  printf 'skip     tests/g1-smoke is not built, so the shipped pair was not checked\n'
fi

# The controls. A module built against the stub but given only nids/ cannot place the import, because
# no database of Sony's knows the executable's library; that refusal is what --emit-import-db answers.
! ELF build "${W}/imp.elf" --oelf "${W}/z.oelf" --prx "${W}/z.prx" >/dev/null 2>&1 \
  || die "an import from an unknown library was placed without the executable's database"
# And a local database may not rename a library nids/ already places, or AC5's rule would hold only
# until a build passed a second --nids.
mkdir -p "${W}/shadow"
sed 's/^module: .*/module: "notlibkernel"/; s/"libprobehost"/"libkernel"/' \
  "${W}/hostdb/host.yaml" > "${W}/shadow/notlibkernel.yaml"
! ELF build "${W}/imp.elf" --oelf "${W}/z.oelf" --prx "${W}/z.prx" \
    --nids "${ORBSDK_ROOT}/nids" --nids "${W}/shadow" >/dev/null 2>&1 \
  || die "a local database was allowed to move libkernel into another module"
printf 'ok       refused: an import from a library no database names, and a local database that\n'
printf '         would move one nids/ already places (AC5 does not weaken when a second one is added)\n'

# --- 10. a module's thread-locals are the loader's to place, not the static link's (ORB-62) --------
# The defect: orbis-clang takes -shared only as the flag that selects orbis-module.cfg and removes it
# from the argv, and the config supplied -pie, so lld linked every .prx as a PIE executable and
# relaxed every thread-local access to local-exec. A loaded module's thread-locals then landed inside
# the EXECUTABLE's static TLS block at offsets the module's own link had chosen. Asserted here on the
# module built at the top of this file, with the old link built beside it as the control - because an
# assertion that cannot fail is not one.
NM="${ORBSDK_LLVM_BIN}/llvm-nm"
tls_counts() {  # $1: an .elf -> "<fs accesses> <tls_get_addr calls> <dtpmod> <dtpoff> <tpoff>"
  local fs gd dm do_ tp
  fs=$("${NM%nm}objdump" -d "$1" | grep -c '%fs:' || true)
  gd=$("${NM%nm}objdump" -d "$1" | grep -c 'tls_get_addr' || true)
  dm=$("${NM%nm}readobj" -r "$1" | grep -c 'R_X86_64_DTPMOD64' || true)
  do_=$("${NM%nm}readobj" -r "$1" | grep -c 'R_X86_64_DTPOFF64' || true)
  tp=$("${NM%nm}readobj" -r "$1" | grep -c 'R_X86_64_TPOFF64' || true)
  printf '%s %s %s %s %s' "${fs}" "${gd}" "${dm}" "${do_}" "${tp}"
}
# The control: the same source linked the old way, -pie instead of -shared, from a copy of the
# config — orbis-clang cannot express it, which is exactly the point being made. ⚠ The copy has to
# live beside the real configs, because every path in them is relative to <CFGDIR>; a copy in a
# temporary directory looks for the sysroot next to itself and does not find it.
PIECFG="${ORBSDK_BIN}/orbis-module-pie-control.cfg"
trap 'rm -rf "${W}"; rm -f "${PIECFG}"' EXIT
sed 's/^-shared$/-pie/' "${ORBSDK_BIN}/orbis-module.cfg" > "${PIECFG}"
"${ORBSDK_LLVM_BIN}/clang" --config="${PIECFG}" -O1 "${W}/mod.c" -o "${W}/mod-pie.elf" 2>&1 \
  | grep -v 'cannot find entry symbol _start' || true
[[ -s ${W}/mod-pie.elf ]] || die "the -pie control module did not link"
read -r p_fs p_gd p_dm p_do p_tp <<<"$(tls_counts "${W}/mod-pie.elf")"
read -r s_fs s_gd s_dm s_do s_tp <<<"$(tls_counts "${W}/mod.elf")"
(( p_dm == 0 && p_do == 0 && p_tp == 0 )) \
  || die "the -pie control has TLS relocations (${p_dm}/${p_do}/${p_tp}); it is supposed to be the broken one"
(( p_gd == 0 )) || die "the -pie control calls __tls_get_addr ${p_gd} times; it is supposed to be local-exec"
# ⚠ DTPMOD64, NOT DTPOFF64. -Bsymbolic resolves a module-local DTPOFF64 at link time, correctly: the
# offset within the module's own block is known. What must be the loader's is which block, which is
# DTPMOD64, and that one cannot be resolved statically.
(( s_dm > 0 )) \
  || die "the module has no DTPMOD64: its thread-locals are still placed by the static link"
(( s_gd > 0 )) || die "the module never calls __tls_get_addr"
(( s_fs < p_fs )) || die "the module still has ${s_fs} %fs: accesses, no fewer than the -pie control's ${p_fs}"
# Every surviving %fs: must be a read of the thread pointer itself, %fs:0x0. A nonzero immediate
# there is a local-exec offset baked in by the static link, which is the defect.
if "${NM%nm}objdump" -d "${W}/mod.elf" | grep -o '%fs:0x[0-9a-f]*' | grep -qv '%fs:0x0$'; then
  die "the module has a %fs: access with a nonzero immediate offset, which is local-exec"
fi
# ⚠ AND -Bsymbolic MUST STILL BE THERE. A plain -shared link makes every symbol preemptible, which on
# a real core is 806 of 906 JUMP_SLOT/GLOB_DAT names the module DEFINES ITSELF - malloc, free,
# __cxa_throw, the whole __je_* set - handed to the loader to pick a module for. Measured on the 2048
# core: JUMP_SLOT 97 under -pie, 759 under plain -shared, 98 with -Bsymbolic. So the count staying
# near the control's is the assertion that the flag has not silently gone away.
jmp() { "${NM%nm}readobj" -r "$1" | grep -c 'R_X86_64_JUMP_SLOT' || true; }
glob() { "${NM%nm}readobj" -r "$1" | grep -c 'R_X86_64_GLOB_DAT' || true; }
p_j=$(jmp "${W}/mod-pie.elf"); s_j=$(jmp "${W}/mod.elf")
p_g=$(glob "${W}/mod-pie.elf"); s_g=$(glob "${W}/mod.elf")
(( s_j <= p_j * 2 && s_g <= p_g * 2 + 4 )) \
  || die "the module has ${s_j} JUMP_SLOT and ${s_g} GLOB_DAT against the control's ${p_j}/${p_g}; \
-Bsymbolic is missing and the module's own malloc is now the loader's to resolve"

# The executable keeps local-exec, which is right: it owns the static TLS block.
read -r e_fs e_gd e_dm e_do e_tp <<<"$(tls_counts "${W}/exe.elf")"
(( e_gd == 0 && e_dm == 0 && e_do == 0 )) \
  || die "the executable went through __tls_get_addr; an executable should keep local-exec"
# The relocations must survive into the .oelf's SCE table, not just exist in the .elf, and the module
# must import the one function that resolves them.
ELF dump "${W}/mod.prx" > "${W}/mod-dump.txt" 2>&1 || die "dump of the module failed"
grep -q '__tls_get_addr' "${W}/mod-dump.txt" || die "the module does not import __tls_get_addr"
python3 - "${W}/mod.oelf" <<'PY' || die "the .oelf lost its TLS relocations"
import struct, sys
d = open(sys.argv[1], "rb").read()
phoff, = struct.unpack_from("<Q", d, 0x20)
pes, pn = struct.unpack_from("<HH", d, 0x36)
ps = [struct.unpack_from("<IIQQQQQQ", d, phoff + i * pes) for i in range(pn)]
base = [x for x in ps if x[0] == 0x61000000][0][2]
dyn = [x for x in ps if x[0] == 2][0]
tv = {}
for i in range(dyn[5] // 16):
    t, v = struct.unpack_from("<QQ", d, dyn[2] + i * 16)
    if t == 0:
        break
    tv.setdefault(t, v)
ro, rn = base + tv[0x6100002F], tv[0x61000031]
seen = set()
for i in range(rn // 24):
    _, info, _ = struct.unpack_from("<QQq", d, ro + i * 24)
    seen.add(info & 0xFFFFFFFF)
sys.exit("the SCE rela table has no DTPMOD64" if 16 not in seen else 0)
PY
printf 'ok       a module goes through __tls_get_addr and an executable does not: %%fs: %s -> %s,\n' "${p_fs}" "${s_fs}"
printf '         __tls_get_addr %s -> %s, DTPMOD64/TPOFF64 0/0 -> %s/%s, and -Bsymbolic keeps\n' \
  "${p_gd}" "${s_gd}" "${s_dm}" "${s_tp}"
printf '         JUMP_SLOT/GLOB_DAT at %s/%s against the control'"'"'s %s/%s (ORB-62)\n' \
  "${s_j}" "${s_g}" "${p_j}" "${p_g}"

# --- 11. byte equivalence against the tool being replaced, while it is still here ------------------
# The acceptance criterion, run on images built in this checkout rather than on a saved pair. The two
# deliberate differences are passed back in: the vendor brand, and the original filename, which
# create-fself records as the path it was handed and orbis-elf reduces to a basename.
#
# ⚠ THE MODULE COMPARED HERE IS THE -pie CONTROL, NOT THE ONE THIS SDK NOW BUILDS, and that is not a
# weakening. What ORB-62 changed is the LINK, not this tool: orbis-elf still reproduces create-fself
# byte for byte on any input it is handed. Comparing the -shared module would compare two different
# images and prove nothing. Section 10 above is what covers the module this SDK actually ships.
FSELF="${ORBSDK_BIN}/orbis-create-fself"
if [[ -x ${FSELF} ]] && "${FSELF}" --help >/dev/null 2>&1; then
  ( cd "${W}" && "${FSELF}" -in=exe.elf -out=ref-exe.oelf --eboot ref-eboot.bin \
      --paid 0x3800000000000011 >/dev/null )
  ( cd "${W}" && "${FSELF}" -in=mod-pie.elf -out=ref-mod.oelf --lib=ref-mod.prx \
      --paid 0x3800000000000011 >/dev/null )
  ELF build "${W}/exe.elf" --oelf "${W}/cmp-exe.oelf" --eboot "${W}/cmp-eboot.bin" \
    --brand OPENORBIS-HOMEBREW --original-filename exe.elf >/dev/null
  ELF build "${W}/mod-pie.elf" --oelf "${W}/cmp-mod.oelf" --prx "${W}/cmp-mod.prx" \
    --brand OPENORBIS-HOMEBREW --original-filename mod-pie.elf >/dev/null
  for pair in exe.oelf:cmp-exe.oelf eboot.bin:cmp-eboot.bin mod.oelf:cmp-mod.oelf mod.prx:cmp-mod.prx; do
    a="ref-${pair%%:*}"; b="${pair#*:}"
    cmp -s "${W}/${a}" "${W}/${b}" || die "${b} is not byte-identical to create-fself's ${a}"
  done
  printf 'ok       .oelf and SELF byte-identical to create-fself, for an executable and a -pie module\n'
else
  printf 'skip     create-fself is gone; the byte comparison has nothing to compare against\n'
fi

# --- the package's param.sfo: the enter button of the system's dialogs is the console's (doc-37) ----
mkdir "${W}/pkg"; head -c 4096 /dev/zero > "${W}/pkg/eboot.bin"
"${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${W}/pkg/eboot.bin" --out-dir "${W}/pkg" --title-id ORBS00007 --title t \
  >"${W}/pkg/log" 2>&1 || { tail -3 "${W}/pkg/log" >&2; die "make-pkg.sh"; }
ELF sfo --out "${W}/attribute.sfo" -- ATTRIBUTE Integer 4 32 >/dev/null
python3 - "${W}/pkg/pkg-stage/sce_sys/param.sfo" "${W}/attribute.sfo" <<'PY' || die "make-pkg.sh does not write ATTRIBUTE 0x20"
import struct, sys
def attribute(path):
    d = open(path, "rb").read()
    keys, data, n = struct.unpack_from("<III", d, 8)
    for i in range(n):
        key, _, _, _, at = struct.unpack_from("<HHIII", d, 20 + 16 * i)
        if d[keys + key:].startswith(b"ATTRIBUTE\0"):
            return struct.unpack_from("<I", d, data + at)[0]
sys.exit(not attribute(sys.argv[1]) == attribute(sys.argv[2]) == 0x20)
PY
printf 'ok       a package lets the console choose the enter button of its dialogs\n'

printf 'ok       orbis-elf\n'

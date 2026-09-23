#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""An imported symbol to the PLT entry the module calls through, and every call site of that entry.

ORB-85. What a caller passes bounds a signature from above where the callee's behaviour only bounds
it from below (ORB-79.2), and this tool is the step between "this module imports sceImeDialogInit"
and "here are the places it calls it". See docs/drafts/orb-85-call-sites.md for the measurements.

Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage

  orbis-callsites.py <image> --symbol NAME...   the call sites of one import, by name
  orbis-callsites.py <image> --nid NID...       the same, by NID, for a name nids/ does not know
  orbis-callsites.py <image> --list             every import, its PLT entry and its call-site count

⚠ THIS TOOL REPORTS ADDRESSES AND NOTHING ELSE. It does not read the argument set-up at a call site,
and that is a measured refusal, not an omission: inferring an arity from a backward instruction scan
was checked against a known table twice on 2026-09-23 and was wrong both times — 3 of 3 wrong for
"which argument register is read before written", 8 of 40 right for "the highest argument register a
caller writes before the call". A backward scan is not dataflow: past the first branch those
registers are scratch, and a thunk hides the real body. The set-up has to be read by running to the
call and looking, which is sigprobe's job in another repository. Adding a backward scan here would
re-open a question that has been answered against the answer key.

⚠ NPXS ONLY — a licence rule, not a preference. Sony's own applications are callers of the whole Sce
surface and answer the question; a retail title's eboot would add its publisher as a rights holder,
a stranger to the question of Sony's interface, for no necessity. /system_ex/app/ holds both and
CUSA* is the retail prefix. The check below is on the path, so it is a reminder and not a guarantee
— it cannot see through a rename. Nothing fetched from a console enters the repository either: the
rule is fetch, measure, let go, commit the number.
"""

import argparse
import os
import re
import struct
import subprocess
import sys

sys.dont_write_bytecode = True
_HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, os.path.join(_HERE, "nids"))
import db  # noqa: E402
from nid import nid  # noqa: E402
from sceelf import decode_id  # noqa: E402

PT_LOAD = 1
PT_DYNAMIC = 2
PF_X = 0x1
PT_GNU_EH_FRAME = 0x6474E550
PT_SCE_DYNLIBDATA = 0x61000000

DT_NEEDED = 1
DT_PLTRELSZ = 2
DT_STRTAB = 5
DT_SYMTAB = 6
DT_RELA = 7
DT_RELASZ = 8
DT_STRSZ = 10
DT_JMPREL = 23
# The SCE spellings of the same tags; tools/orbis-elf.py names the whole ladder.
DT_SCE_MODULE_INFO = 0x6100000D
DT_SCE_NEEDED_MODULE = 0x6100000F
DT_SCE_EXPORT_LIB = 0x61000013
DT_SCE_IMPORT_LIB = 0x61000015
DT_SCE_JMPREL = 0x61000029
DT_SCE_PLTRELSZ = 0x6100002D
DT_SCE_RELA = 0x6100002F
DT_SCE_RELASZ = 0x61000031
DT_SCE_STRTAB = 0x61000035
DT_SCE_STRSZ = 0x61000037
DT_SCE_SYMTAB = 0x61000039
DT_SCE_SYMTABSZ = 0x6100003F

R_X86_64_64 = 1
R_X86_64_GLOB_DAT = 6
R_X86_64_JUMP_SLOT = 7
R_X86_64_RELATIVE = 8
ENDBR64 = bytes.fromhex("f30f1efa")
# A bind-now PLT entry on this console: `jmp *slot(%rip)` and ten int3. Measured on libSceIme.sprx
# and on NPXS20001's eboot.bin — 16-byte stride, no push/jmp header, no PLT0.
JMP_RIP = bytes.fromhex("ff25")
# A title id as /system_ex/app spells one: four letters and five digits. NPXS is Sony's own.
TITLE_ID = re.compile(r"^([A-Z]{4})(\d{5})$")


def die(msg):
    print(f"FAILED  {msg}", file=sys.stderr)
    sys.exit(1)


def check_scope(path):
    """Refuse a retail title by its path. See the module docstring: this is the licence rule, and a
    path is the only thing in reach to check it against."""
    real = os.path.realpath(path)
    for part in real.split(os.sep):
        m = TITLE_ID.match(part)
        if m and m.group(1) != "NPXS":
            die(f"{path}: {part} is not an NPXS title. Only Sony's own applications are in scope "
                f"for this tool — a retail title's publisher is a rights holder this question does "
                f"not need. See the rule in this file's docstring")


# --- the image -----------------------------------------------------------------------------------

class Image:
    """A decrypted PS4 image — a .sprx or an eboot.bin off the console, or a plain ELF built here.
    Both spellings of the dynamic tags are read, because the SCE tags hold what a normal ELF's
    DT_JMPREL/DT_SYMTAB/DT_STRTAB hold and a control module built with the pinned clang uses the
    normal ones.

    The symbol table is read by index and unfiltered, which is why this is not tools/nids/sceelf.py:
    a relocation names a symbol by index, and sceelf.py's list drops every symbol whose name is not
    `<nid>#<lib>#<mod>`, so an index into it is not an index into the table."""

    def __init__(self, path):
        self.path = path
        self.data = open(path, "rb").read()
        d = self.data
        if d[:4] != b"\x7fELF":
            die(f"{path}: not an ELF. A SELF has to be decrypted first — GoldHEN's FTP server does "
                f"that on the way out, so fetch the file over FTP rather than copying it")
        if d[4] != 2 or d[5] != 1:
            die(f"{path}: not a little-endian 64-bit ELF")
        phoff, = struct.unpack_from("<Q", d, 0x20)
        phentsize, phnum = struct.unpack_from("<HH", d, 0x36)
        self.phdrs = [struct.unpack_from("<IIQQQQQQ", d, phoff + i * phentsize)
                      for i in range(phnum)]
        self.exec_segs = [p for p in self.phdrs if p[0] == PT_LOAD and p[1] & PF_X]
        if not self.exec_segs:
            die(f"{path}: no executable PT_LOAD")
        dyn = [p for p in self.phdrs if p[0] == PT_DYNAMIC]
        if not dyn:
            die(f"{path}: no PT_DYNAMIC, so it imports nothing")
        lib = [p for p in self.phdrs if p[0] == PT_SCE_DYNLIBDATA]
        # PT_SCE_DYNLIBDATA's tables are at offsets from its own start; a plain ELF's are addresses.
        self.sce = bool(lib)
        self.base = lib[0][2] if lib else 0
        self.tags = []
        for i in range(dyn[0][5] // 16):
            t, v = struct.unpack_from("<QQ", d, dyn[0][2] + i * 16)
            if t == 0:
                break
            self.tags.append((t, v))
        self.tv = {}
        for t, v in self.tags:
            self.tv.setdefault(t, v)

        def table(sce_tag, tag):
            """(file offset, byte size) of one table, whichever spelling names it."""
            if sce_tag in self.tv:
                return self.base + self.tv[sce_tag], None
            if tag in self.tv:
                return self.offset(self.tv[tag]), None
            return None, None

        stroff, _ = table(DT_SCE_STRTAB, DT_STRTAB)
        if stroff is None:
            die(f"{path}: no string table")
        self.stroff = stroff
        self.strsz = self.tv.get(DT_SCE_STRSZ, self.tv.get(DT_STRSZ, 0))
        self.symoff, _ = table(DT_SCE_SYMTAB, DT_SYMTAB)
        # A plain ELF has no DT_SYMTABSZ; its symbol table ends where the string table begins, which
        # is how every ELF reader that has no section headers does it.
        self.symsz = self.tv.get(DT_SCE_SYMTABSZ)
        if self.symsz is None:
            self.symsz = max(0, self.stroff - self.symoff)
        self.jmprel, _ = table(DT_SCE_JMPREL, DT_JMPREL)
        self.pltrelsz = self.tv.get(DT_SCE_PLTRELSZ, self.tv.get(DT_PLTRELSZ, 0))
        self.rela, _ = table(DT_SCE_RELA, DT_RELA)
        self.relasz = self.tv.get(DT_SCE_RELASZ, self.tv.get(DT_RELASZ, 0))
        self.symbols = self._symbols()
        self.libs, self.mods, self.module = self._libraries()
        self.imports = self._imports()

    def offset(self, vaddr):
        for p in self.phdrs:
            if p[0] == PT_LOAD and p[3] <= vaddr < p[3] + p[5]:
                return p[2] + (vaddr - p[3])
        die(f"{self.path}: vaddr 0x{vaddr:x} is in no loadable segment")

    def string(self, off):
        end = self.data.index(b"\0", self.stroff + off)
        return self.data[self.stroff + off:end].decode("utf-8", "replace")

    def _symbols(self):
        out = []
        for i in range(self.symsz // 24):
            st_name, st_info, _, st_shndx, st_value, st_size = struct.unpack_from(
                "<IBBHQQ", self.data, self.symoff + i * 24)
            out.append({"idx": i, "name": self.string(st_name), "info": st_info,
                        "shndx": st_shndx, "value": st_value, "size": st_size})
        return out

    def _libraries(self):
        libs, mods, module = {}, {}, None
        for t, v in self.tags:
            name, ident = v & 0xFFFFFFFF, v >> 48
            if t in (DT_SCE_EXPORT_LIB, DT_SCE_IMPORT_LIB):
                libs[ident] = self.string(name)
            elif t == DT_SCE_NEEDED_MODULE:
                mods[ident] = self.string(name)
            elif t == DT_SCE_MODULE_INFO:
                module = self.string(name)
                mods[ident] = module
        if module is None:
            module = os.path.basename(self.path)
        return libs, mods, module

    def needed(self):
        return [self.string(v) for t, v in self.tags if t == DT_NEEDED]

    def _imports(self):
        """One entry per undefined symbol, with every place the image names it: the PLT GOT slots
        DT_SCE_JMPREL writes, and the data words DT_SCE_RELA writes.

        The list starts from the symbol table and not from the JMPREL table because an import need
        not have a PLT entry at all: 22 of NPXS20001's 2768 imports and 2 of libSceIme's 40 are named
        only by a data relocation. Those have no call site by construction, and reporting them as
        absent rather than as uncalled is the difference between the two.

        ⚠ An R_X86_64_64 that names an import writes the callee's own address into a data word, so
        the call through that word is an indirect call this tool can only find if something loads the
        word by a rip-relative address. That is why "0 call sites" and "not used" are different
        answers, and the report keeps them apart."""
        by_sym = {}
        for s in self.symbols:
            # Nameless or LOCAL: index 0 and the LOCAL/SECTION placeholder at index 1 that every
            # image carries (tools/orbis-elf.py build_symbols writes ours). Neither is an import.
            if s["shndx"] or not s["name"] or (s["info"] >> 4) == 0:
                continue
            parts = s["name"].split("#")
            ent = {"sym": s, "raw": s["name"], "nid": s["name"], "lib": None, "mod": None,
                   "slots": [], "data": []}
            if len(parts) == 3:
                ent["nid"] = parts[0]
                ent["lib"] = self.libs.get(decode_id(parts[1]))
                ent["mod"] = self.mods.get(decode_id(parts[2]))
            by_sym[s["idx"]] = ent
        other = {}
        for base, size, kind in ((self.jmprel, self.pltrelsz, "slots"),
                                 (self.rela, self.relasz, "data")):
            if not base or not size:
                continue
            for i in range(size // 24):
                r_off, r_info, r_add = struct.unpack_from("<QQq", self.data, base + i * 24)
                rtype, si = r_info & 0xFFFFFFFF, r_info >> 32
                ent = by_sym.get(si)
                if ent is None:
                    continue                       # a relocation against a defined symbol or none
                if kind == "slots" and rtype == R_X86_64_JUMP_SLOT:
                    ent["slots"].append(r_off)
                elif kind == "data" and rtype in (R_X86_64_64, R_X86_64_GLOB_DAT):
                    ent["data"].append((r_off, rtype, r_add))
                else:
                    other[rtype] = other.get(rtype, 0) + 1
        if other:
            print(f"warning  {self.path}: {sum(other.values())} relocation(s) naming an import have "
                  f"a type this tool does not place: {sorted(other)}", file=sys.stderr)
        return [by_sym[k] for k in sorted(by_sym)]


# --- the PLT -------------------------------------------------------------------------------------

def plt_entries(img):
    """GOT slot -> the address a caller calls to reach it. Found by scanning the executable segments
    for `jmp *disp32(%rip)` whose target is a slot the JMPREL table writes, rather than by assuming
    where the PLT is: nothing in the image points at it, and a .sprx off the console has no section
    headers at all (measured: libSceIme.sprx and NPXS20001's eboot.bin have e_shnum 0).

    An entry's address is the jump's own, unless the four bytes in front of it are endbr64, in which
    case the call lands there instead. ⚠ No PS4 image measured has endbr64 — this console predates
    CET — so that branch is for a control module built by a modern linker, and is untested here."""
    slots = {s for e in img.imports for s in e["slots"]}
    found = {}
    for p in img.exec_segs:
        blob = img.data[p[2]:p[2] + p[5]]
        i = 0
        while True:
            i = blob.find(JMP_RIP, i)
            if i < 0:
                break
            disp, = struct.unpack_from("<i", blob, i + 2)
            at = p[3] + i
            target = at + 6 + disp
            if target in slots:
                entry = at
                if i >= 4 and blob[i - 4:i] == ENDBR64:
                    entry = at - 4
                found.setdefault(target, []).append({"entry": entry, "jmp": at})
            i += 1
    return found


# --- the functions a call site sits in -----------------------------------------------------------

def functions(img):
    """[(start, end, name)] from .eh_frame_hdr's binary-search table: one entry per FDE, sorted by
    address, and the FDE gives the extent. This is the only account of function boundaries a
    stripped console image carries — 30 489 FDEs in NPXS20001's eboot, 266 in libSceIme.sprx — and
    it is a real extent rather than "the next symbol along". Exported symbols name the ones they
    start, which for an eboot is almost none: it exports nothing."""
    eh = [p for p in img.phdrs if p[0] == PT_GNU_EH_FRAME]
    out = []
    if eh:
        off, va = eh[0][2], eh[0][3]
        d = img.data
        ver, table_enc = d[off], d[off + 3]
        # DW_EH_PE_datarel|sdata4 for the table, DW_EH_PE_pcrel|sdata4 for eh_frame_ptr: what both
        # console images carry. Anything else is reported rather than misread.
        if ver != 1 or table_enc != 0x3B:
            print(f"warning  {img.path}: .eh_frame_hdr version {ver} table encoding 0x{table_enc:x} "
                  f"is not the measured 1/0x3b; no function extents", file=sys.stderr)
        else:
            count, = struct.unpack_from("<I", d, off + 8)
            for i in range(count):
                loc, fde = struct.unpack_from("<ii", d, off + 12 + i * 8)
                fo = img.offset(va + fde)
                pcbeg, = struct.unpack_from("<i", d, fo + 8)
                pcrange, = struct.unpack_from("<I", d, fo + 12)
                start = va + fde + 8 + pcbeg
                if start != va + loc:
                    die(f"{img.path}: FDE {i} starts at 0x{start:x}, the table says 0x{va + loc:x}")
                out.append([start, start + pcrange, None])
    names = {}
    for s in img.symbols:
        if s["shndx"] and s["value"] and (s["info"] & 0xF) == 2:
            names.setdefault(s["value"], s["name"].split("#")[0])
    for f in out:
        f[2] = names.get(f[0])
    out.sort()
    return out


def containing(funcs, addr):
    lo, hi = 0, len(funcs)
    while lo < hi:
        mid = (lo + hi) // 2
        if funcs[mid][0] <= addr:
            lo = mid + 1
        else:
            hi = mid
    if lo == 0:
        return None
    f = funcs[lo - 1]
    return f if addr < f[1] else None


# --- the disassembly -----------------------------------------------------------------------------

# `      25: jae 0x45 <PT_LOAD#0+0x45>` — llvm-objdump with --no-show-raw-insn, one tab before the
# mnemonic and one after it.
INSN = re.compile(r"^\s*([0-9a-f]+):\s*\t(\S+)\t?(.*)$")
# A branch's whole operand, and nothing else: `0x138` or `0x138 <PT_LOAD#0+0x138>`. Anchored at both
# ends on purpose — `movl 0xb8(%r13), %ebx` used to count as a call to the PLT entry at 0xb8, which
# is what a rule that reads a displacement as an address does.
DIRECT = re.compile(r"^0x([0-9a-f]+)(?:\s+<[^>]*>)?$")
# The operand of a memory-indirect branch, and the resolved address llvm-objdump prints behind it.
RIP_MEM = re.compile(r"\*[^,]*\(%rip\)")
COMMENT = re.compile(r"#\s*0x([0-9a-f]+)")


def disassemble(img, objdump, wanted):
    """Every instruction of every executable segment whose text mentions one of `wanted` (a set of
    addresses), as (address, mnemonic, operands). llvm-objdump is the decoder rather than a byte
    pattern or a decoder of our own: `call rel32` is `e8` and so is a `.byte 0xe8` in a jump table,
    so a grep for the pattern cannot tell code from data, and a decoder is a large new surface for
    nothing. ⚠ A linear disassembler still cannot tell code from data — data in the text segment
    desynchronises the stream, and a call site inside a region the disassembler got wrong is a false
    positive this tool cannot rule out.

    Each segment is disassembled from its first byte so the stream starts synchronised. The filter
    is a substring test on the printed line, which only ever over-selects — the parse in call_sites
    decides. With more addresses than needles pays for (--list asks about every import at once) the
    filter falls back to "the line has an operand with an address in it at all"."""
    needles = [f"0x{a:x}" for a in wanted] if len(wanted) <= 64 else None
    for p in img.exec_segs:
        cmd = [objdump, "-d", "--no-show-raw-insn", f"--start-address=0x{p[3]:x}",
               f"--stop-address=0x{p[3] + p[5]:x}", img.path]
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        for line in proc.stdout:
            if needles is None:
                if "0x" not in line:
                    continue
            elif not any(n in line for n in needles):
                continue
            m = INSN.match(line)
            if m:
                yield int(m.group(1), 16), m.group(2), m.group(3).strip()
        err = proc.stderr.read()
        proc.wait()
        # The range filter makes llvm-objdump warn about every section the range misses, which for a
        # console image is the data segment it synthesised. Anything else is passed on.
        for ln in err.splitlines():
            if "no section overlaps the range" not in ln:
                print(ln, file=sys.stderr)
        if proc.returncode != 0:
            die(f"{' '.join(cmd)}: exit {proc.returncode}")


def call_sites(img, objdump, targets):
    """targets: {address: (kind, key)}, where kind is "plt" for a PLT entry a call lands on, "got"
    for the GOT slot behind it, and "data" for a data word the relocations fill with the callee's
    address; key identifies the import all of them belong to. Returns
    [(addr, class, mnemonic, operands, key)].

    Four classes, and the fourth is the honest one:
      call      a direct call to the PLT entry
      tail      a direct jmp to it, which is a call whose return is the caller's
      indirect  a call or jmp through the GOT slot or through a data word that holds the callee's
                address — the PLT entry is bypassed, the callee is the same
      ref       any other instruction whose rip-relative operand resolves to one of those addresses:
                a function pointer being taken. What is called through it, and where, is not decided
                here, and saying so rather than guessing is the point.

    A direct target is read only from a branch's whole operand and a ref only from the address
    llvm-objdump resolves behind `#`, so a displacement that happens to equal a PLT entry cannot
    become a call site."""
    out = []
    for addr, mnem, ops in disassemble(img, objdump, set(targets)):
        branch = mnem.rstrip("q") in ("call", "jmp")
        d = DIRECT.match(ops) if branch else None
        direct = targets.get(int(d.group(1), 16)) if d else None
        c = COMMENT.search(ops)
        mem = targets.get(int(c.group(1), 16)) if c else None
        if branch and direct and direct[0] == "plt":
            out.append((addr, "call" if mnem.startswith("call") else "tail", mnem, ops, direct[1]))
        elif branch and mem and mem[0] in ("got", "data") and RIP_MEM.search(ops):
            out.append((addr, "indirect", mnem, ops, mem[1]))
        elif direct or mem:
            out.append((addr, "ref", mnem, ops, (direct or mem)[1]))
    return out


# --- the report ----------------------------------------------------------------------------------

def nid_names(dirs):
    """NID -> name, from the nids/ database, so a report can say sceImeDialogInit where the image
    says Ou3iL1abvng."""
    out = {}
    for d in dirs:
        for mod in db.read_all(d).values():
            for lib in mod["libraries"]:
                for s in lib["symbols"]:
                    out.setdefault(s["nid"], s["name"])
    return out


def resolve_wanted(img, names, nids):
    """The imports the command line asked for, by name or by NID."""
    by_nid = {}
    for e in img.imports:
        for key in (e["nid"], e["raw"]):
            # A control module built here keeps its plain names, so a name matches either the NID a
            # console image spells it as or the name itself — and for a plain name those are equal,
            # which is why an entry is added once per key and not once per spelling.
            if e not in by_nid.setdefault(key, []):
                by_nid[key].append(e)
    want, missing = [], []
    for name in names:
        n = nid(name)
        if n in by_nid:
            want += by_nid[n]
        elif name in by_nid:
            want += by_nid[name]
        else:
            missing.append(f"{name} (nid {n})")
    for n in nids:
        if n in by_nid:
            want += by_nid[n]
        else:
            missing.append(n)
    seen, unique = set(), []
    for e in want:
        if e["sym"]["idx"] not in seen:
            seen.add(e["sym"]["idx"])
            unique.append(e)
    want = unique
    if missing:
        # Not a failure on its own: a symbol the module does not import has no call sites, which is
        # the answer to "does it call this". It is a failure when nothing was found at all.
        print(f"note     {img.path} imports none of: {' '.join(missing)}", file=sys.stderr)
    return want


def report(entry, plt, funcs, sites, table, quiet):
    name = table.get(entry["nid"], "")
    if "#" in entry["raw"]:
        print(f"{name or entry['nid']}  nid {entry['nid']}  lib {entry['lib'] or '?'}  "
              f"mod {entry['mod'] or '?'}")
    else:
        # A plain name: an image built here, or a console image's module_start/module_stop.
        print(f"{entry['raw']}")
    stubs = [s for slot in entry["slots"] for s in plt.get(slot, [])]
    kinds = {}
    for site in sites:
        kinds[site[1]] = kinds.get(site[1], 0) + 1
    where = []
    if stubs:
        where.append("plt " + " ".join("0x%x" % s["entry"] for s in stubs))
    if entry["slots"]:
        where.append("got " + " ".join("0x%x" % s for s in entry["slots"]))
        if not stubs:
            where.append("NO PLT ENTRY: nothing jumps through that slot")
    if entry["data"]:
        # A data word the loader fills with the callee's own address: a pointer table, a vtable or a
        # wrapper. It is not a call site; it is where one gets its target from.
        where.append("pointer " + " ".join("0x%x" % r[0] for r in entry["data"][:8])
                     + (" ..." if len(entry["data"]) > 8 else ""))
    if not entry["slots"] and not entry["data"]:
        where.append("no relocation names it, so nothing in this image can reach it")
    counts = ", ".join(f"{k} {v}" for k, v in sorted(kinds.items()))
    print(f"  {'  '.join(where)}  {len(sites)} site(s)" + (f": {counts}" if sites else ""))
    if quiet:
        return
    for addr, cls, mnem, ops, _ in sites:
        f = containing(funcs, addr)
        fname = f and (table.get(f[2], f[2]) if f[2] else f"fn_{f[0]:x}")
        where = "no function" if f is None else (
            f"{fname} 0x{f[0]:x}+0x{addr - f[0]:x} (0x{f[0]:x}..0x{f[1]:x})")
        print(f"    {cls:8} 0x{addr:x}  {where}\t{mnem} {ops}")


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("image", help="a decrypted .sprx or eboot.bin, or a plain ELF built here")
    p.add_argument("--symbol", action="append", default=[], help="an imported symbol; repeatable")
    p.add_argument("--nid", action="append", default=[], help="an imported NID; repeatable")
    p.add_argument("--list", action="store_true",
                   help="every import, its PLT entry and how many sites call it")
    p.add_argument("--quiet", action="store_true", help="counts only, no call sites")
    p.add_argument("--nids", action="append", default=[],
                   help="a directory in nids/ format, for NID -> name (default: beside this script)")
    p.add_argument("--objdump", default=None,
                   help="the disassembler (default: $ORBSDK_LLVM_BIN/llvm-objdump, else the PATH's)")
    a = p.parse_args()
    # scripts/env.sh sets ORBSDK_LLVM_BIN without exporting it, so a caller that wants the pinned
    # LLVM passes --objdump; an unset or empty variable must not become "/llvm-objdump" quietly
    # (⚠ ORB-83: env.sh also yields silently wrong paths when sourced by anything but bash).
    if a.objdump is None:
        bindir = os.environ.get("ORBSDK_LLVM_BIN", "")
        a.objdump = os.path.join(bindir, "llvm-objdump") if bindir else "llvm-objdump"
    if os.sep in a.objdump and not os.access(a.objdump, os.X_OK):
        die(f"no disassembler at {a.objdump}; pass --objdump $ORBSDK_LLVM_BIN/llvm-objdump")
    if not a.nids:
        a.nids = [os.path.normpath(os.path.join(_HERE, "..", "nids"))]
    if not (a.symbol or a.nid or a.list):
        p.error("nothing asked for: pass --symbol, --nid or --list")

    check_scope(a.image)
    img = Image(a.image)
    table = nid_names([d for d in a.nids if os.path.isdir(d)])
    plt = plt_entries(img)
    funcs = functions(img)
    withplt = sum(1 for e in img.imports if any(s in plt for s in e["slots"]))
    print(f"# {a.image}")
    print(f"  module      {img.module}  ({'SCE' if img.sce else 'plain ELF'} dynamic tags)")
    print(f"  imports     {len(img.imports)} undefined symbols, {withplt} with a PLT entry, "
          f"{sum(1 for e in img.imports if e['data'])} with a data pointer, "
          f"{len(funcs)} functions with an extent")
    print(f"  needed      {' '.join(img.needed()) or '(none)'}")

    if a.list:
        # In PLT order, which is the order the import tables are laid out in and the order a reader
        # can check against a disassembly of the PLT.
        wanted = sorted(img.imports,
                        key=lambda e: (e["slots"] or [r[0] for r in e["data"]] or [1 << 63])[0])
    else:
        wanted = resolve_wanted(img, a.symbol, a.nid)
        if not wanted:
            die("none of the symbols asked for is imported by this image")

    targets = {}
    for e in wanted:
        key = e["sym"]["idx"]
        for slot in e["slots"]:
            targets[slot] = ("got", key)
            for s in plt.get(slot, []):
                targets[s["entry"]] = ("plt", key)
                targets[s["jmp"]] = ("plt", key)
        for r_off, _, _ in e["data"]:
            targets.setdefault(r_off, ("data", key))
    sites = call_sites(img, a.objdump, targets) if targets else []

    # The PLT stub itself reads the slot it serves, so it matches as an indirect call to it. It is
    # the definition of the entry, not a call site, and dropping it is not a heuristic: its address
    # is one this tool found.
    stub_at = {s["jmp"] for e in wanted for slot in e["slots"] for s in plt.get(slot, [])}
    per = {}
    for site in sites:
        if site[0] in stub_at:
            continue
        per.setdefault(site[4], []).append(site)
    for e in wanted:
        report(e, plt, funcs, per.get(e["sym"]["idx"], []), table, a.quiet)
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)

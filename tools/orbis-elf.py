#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Sony ELF post-processing: a linked ET_DYN image - a -pie executable or a -shared module - to an
.oelf and a fake-signed SELF, a dumper for either, and the .gp4 project file PkgTool.Core builds a
package from. ORB-26; see doc-22 for the measured shapes this was written from and for the clean
room it was written in.

Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage

  orbis-elf.py build <in.elf> --oelf <out.oelf> (--eboot <eboot.bin> | --prx <out.prx>)
                     [--paid 0x...] [--module-name NAME] [--lib-name NAME]
                     [--export NAME]... [--export-list FILE] [--export-all]
                     [--emit-import-db <dir>] [--nids <dir>]... [--sdk-version 0x...]
                     [--original-filename NAME]
  orbis-elf.py dump <file>...            SCE tags, module and library tables, symbols
  orbis-elf.py gp4 --out <pkg.gp4> --content-id <id> --file <path>...
  orbis-elf.py sfo --out <param.sfo> -- [KEY Utf8|Integer MAXSIZE VALUE]...
"""

import argparse
import hashlib
import os
import struct
import sys
import time

sys.dont_write_bytecode = True
# realpath, not abspath: a checkout reaches this script through build/share/orbsdk/tools,
# which is a symlink, and the NID modules and database sit beside the real file.
_HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, os.path.join(_HERE, "nids"))
import db  # noqa: E402
from nid import nid  # noqa: E402
from sceelf import SceElf  # noqa: E402

# --- the constants, all of them measured; doc-22 names the image each came from ------------------

ET_DYN = 3
ET_SCE_EXEC_ASLR = 0xFE10        # an executable: eboot.bin
ET_SCE_DYNAMIC = 0xFE18          # a loadable module: .prx
EM_X86_64 = 62
EI_ABIVERSION = 7
SCE_ABIVERSION = 9               # 0 in the linker's output, 9 in every image that has run

PT_LOAD = 1
PT_DYNAMIC = 2
PT_INTERP = 3
PT_TLS = 7
PT_GNU_EH_FRAME = 0x6474E550
PT_GNU_STACK = 0x6474E551
PT_GNU_RELRO = 0x6474E552
PT_SCE_DYNLIBDATA = 0x61000000
PT_SCE_PROCPARAM = 0x61000001
PT_SCE_MODULEPARAM = 0x61000002
PT_SCE_RELRO = 0x61000010

SHT_NOBITS = 8
SHF_ALLOC = 0x2
SHF_TLS = 0x400

DT_NEEDED = 1
DT_PLTRELSZ = 2
DT_PLTGOT = 3
DT_STRTAB = 5
DT_SYMTAB = 6
DT_RELA = 7
DT_RELASZ = 8
DT_RELAENT = 9
DT_STRSZ = 10
DT_SYMENT = 11
DT_INIT = 12
DT_FINI = 13
DT_PLTREL = 20
DT_DEBUG = 21
DT_TEXTREL = 22
DT_JMPREL = 23
DT_INIT_ARRAY = 25
DT_FINI_ARRAY = 26
DT_INIT_ARRAYSZ = 27
DT_FINI_ARRAYSZ = 28
DT_FLAGS = 30
DF_TEXTREL = 0x4

# ⚠ 0x6100002b carries DT_PLTREL's value (7) and 0x6100002d carries DT_PLTRELSZ's (the byte count),
# which is the opposite of what the numbering suggests. In doc-22 section 2's reference images
# 0x6100002d held 0xd38 and 0x870, exactly their inputs' DT_PLTRELSZ, while 0x6100002b held 7,
# which is DT_RELA. ⚠ THOSE ARE THE REFERENCE IMAGES' NUMBERS, NOT TODAY'S BUILD: the files now
# called g1smoke.oelf and g1mod.oelf hold 0xd20 and 0x888 (ORB-64). The identification is what
# matters and it has not moved.
# Named after what they were measured to hold; doc-22 section 9 records the correction.
DT_SCE_FINGERPRINT = 0x61000007
DT_SCE_ORIGINAL_FILENAME = 0x61000009
DT_SCE_MODULE_INFO = 0x6100000D
DT_SCE_NEEDED_MODULE = 0x6100000F
DT_SCE_MODULE_ATTR = 0x61000011
DT_SCE_EXPORT_LIB = 0x61000013
DT_SCE_IMPORT_LIB = 0x61000015
DT_SCE_EXPORT_LIB_ATTR = 0x61000017
DT_SCE_IMPORT_LIB_ATTR = 0x61000019
DT_SCE_HASH = 0x61000025
DT_SCE_PLTGOT = 0x61000027
DT_SCE_JMPREL = 0x61000029
DT_SCE_PLTREL = 0x6100002B
DT_SCE_PLTRELSZ = 0x6100002D
DT_SCE_RELA = 0x6100002F
DT_SCE_RELASZ = 0x61000031
DT_SCE_RELAENT = 0x61000033
DT_SCE_STRTAB = 0x61000035
DT_SCE_STRSZ = 0x61000037
DT_SCE_SYMTAB = 0x61000039
DT_SCE_SYMENT = 0x6100003B
DT_SCE_HASHSZ = 0x6100003D
DT_SCE_SYMTABSZ = 0x6100003F

DT_NAMES = {
    DT_NEEDED: "DT_NEEDED", DT_PLTRELSZ: "DT_PLTRELSZ", DT_PLTGOT: "DT_PLTGOT", DT_STRTAB: "DT_STRTAB",
    DT_SYMTAB: "DT_SYMTAB", DT_RELA: "DT_RELA", DT_RELASZ: "DT_RELASZ", DT_RELAENT: "DT_RELAENT",
    DT_STRSZ: "DT_STRSZ", DT_SYMENT: "DT_SYMENT", DT_INIT: "DT_INIT", DT_FINI: "DT_FINI",
    14: "DT_SONAME", DT_PLTREL: "DT_PLTREL", DT_DEBUG: "DT_DEBUG", DT_TEXTREL: "DT_TEXTREL",
    DT_JMPREL: "DT_JMPREL", DT_INIT_ARRAY: "DT_INIT_ARRAY", DT_FINI_ARRAY: "DT_FINI_ARRAY",
    DT_INIT_ARRAYSZ: "DT_INIT_ARRAYSZ", DT_FINI_ARRAYSZ: "DT_FINI_ARRAYSZ", DT_FLAGS: "DT_FLAGS",
    4: "DT_HASH", 0x6FFFFFFB: "DT_FLAGS_1", 0x6FFFFFF9: "DT_RELACOUNT", 0x6FFFFEF5: "DT_GNU_HASH",
    DT_SCE_FINGERPRINT: "DT_SCE_FINGERPRINT", DT_SCE_ORIGINAL_FILENAME: "DT_SCE_ORIGINAL_FILENAME",
    DT_SCE_MODULE_INFO: "DT_SCE_MODULE_INFO", DT_SCE_NEEDED_MODULE: "DT_SCE_NEEDED_MODULE",
    DT_SCE_MODULE_ATTR: "DT_SCE_MODULE_ATTR", DT_SCE_EXPORT_LIB: "DT_SCE_EXPORT_LIB",
    DT_SCE_IMPORT_LIB: "DT_SCE_IMPORT_LIB", DT_SCE_EXPORT_LIB_ATTR: "DT_SCE_EXPORT_LIB_ATTR",
    DT_SCE_IMPORT_LIB_ATTR: "DT_SCE_IMPORT_LIB_ATTR", DT_SCE_HASH: "DT_SCE_HASH",
    DT_SCE_PLTGOT: "DT_SCE_PLTGOT", DT_SCE_JMPREL: "DT_SCE_JMPREL", DT_SCE_PLTREL: "DT_SCE_PLTREL",
    DT_SCE_PLTRELSZ: "DT_SCE_PLTRELSZ", DT_SCE_RELA: "DT_SCE_RELA", DT_SCE_RELASZ: "DT_SCE_RELASZ",
    DT_SCE_RELAENT: "DT_SCE_RELAENT", DT_SCE_STRTAB: "DT_SCE_STRTAB", DT_SCE_STRSZ: "DT_SCE_STRSZ",
    DT_SCE_SYMTAB: "DT_SCE_SYMTAB", DT_SCE_SYMENT: "DT_SCE_SYMENT", DT_SCE_HASHSZ: "DT_SCE_HASHSZ",
    DT_SCE_SYMTABSZ: "DT_SCE_SYMTABSZ",
}
PT_NAMES = {
    PT_LOAD: "PT_LOAD", PT_DYNAMIC: "PT_DYNAMIC", PT_INTERP: "PT_INTERP", 4: "PT_NOTE",
    6: "PT_PHDR", PT_TLS: "PT_TLS", PT_GNU_EH_FRAME: "PT_GNU_EH_FRAME", PT_GNU_STACK: "PT_GNU_STACK",
    PT_GNU_RELRO: "PT_GNU_RELRO", PT_SCE_DYNLIBDATA: "PT_SCE_DYNLIBDATA",
    PT_SCE_PROCPARAM: "PT_SCE_PROCPARAM", PT_SCE_MODULEPARAM: "PT_SCE_MODULEPARAM",
    PT_SCE_RELRO: "PT_SCE_RELRO",
}

STB = {0: "LOCAL", 1: "GLOBAL", 2: "WEAK"}

PAGE = 0x4000                    # the console's page, and every segment's p_align
SCE_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-"

# The vendor brand at the start of PT_SCE_DYNLIBDATA. Nothing in the image points at it: DT_SCE_STRTAB
# is 0x18, so these bytes only exist to push the string table off zero. It must stay 24 bytes long,
# because shortening it would move the string table and every offset after it.
BRAND = b"ORBSDK-ORB26".ljust(0x18, b"\0")

# The process and module parameter blocks the crt emits (runtime/crt/crt1.c, crtlib.c). Checked, not
# written: a wrong magic here means the image was linked without orbsdk's crt and the loader would
# refuse it far later, on the console.
PROCPARAM_MAGIC = b"ORBI"
# A u32 at +8, with a u32 version behind it - the same reading as doc-22 section 6 and as
# runtime/crt/crtlib.c's struct. (An earlier draft read the pair as one u64; doc-22 section 9
# records that correction.)
MODULEPARAM_MAGIC = 0x3C13F4BF
DEFAULT_SDK_VERSION = 0x01000051

SELF_MAGIC = 0x1D3D154F
DEFAULT_PAID = 0x3800000000000011


def die(msg):
    print(f"FAILED  {msg}", file=sys.stderr)
    sys.exit(1)


def warn(msg):
    print(f"warning  {msg}", file=sys.stderr)


def align(v, a):
    return (v + a - 1) & ~(a - 1)


def sce_id(v):
    """A module or library id in Sony's base64 alphabet, as a symbol's `#lib#mod` suffix spells it:
    id 0 is "A", id 1 is "B", id 64 is "BA"."""
    if v == 0:
        return SCE_ALPHABET[0]
    out = ""
    while v:
        out = SCE_ALPHABET[v & 63] + out
        v >>= 6
    return out


# --- a plain reader for the ELF the linker wrote --------------------------------------------------

# ⚠ UNUSED, AND THE RULE IT DESCRIBES IS NOT THE ONE THAT SHIPPED. Nothing in tools/, tests/,
# scripts/ or cmake/ reads STT_TLS or Sym.stype (ORB-64). What decides whether a symbol is
# exported is whether a relocation names it - see pick_exports - not its type, so the TLS case
# needs no special handling. Both are kept because a dumper reading st_info by name is the
# obvious next use for them; delete them together if that never arrives.
STT_TLS = 6   # a TLS symbol's st_value is its offset in the block, so 0 is valid


class Sym:
    __slots__ = ("idx", "name", "info", "other", "shndx", "value", "size")

    def __init__(self, idx, name, info, other, shndx, value, size):
        self.idx, self.name, self.info, self.other = idx, name, info, other
        self.shndx, self.value, self.size = shndx, value, size

    @property
    def bind(self):
        return self.info >> 4

    @property
    def stype(self):
        """STT_*: 0 notype, 1 object, 2 func, 6 tls."""
        return self.info & 0xF

    @property
    def defined(self):
        return self.shndx != 0


class Phdr:
    __slots__ = ("type", "flags", "offset", "vaddr", "paddr", "filesz", "memsz", "align")

    def __init__(self, t, fl, off, va, pa, fsz, msz, al):
        self.type, self.flags, self.offset, self.vaddr = t, fl, off, va
        self.paddr, self.filesz, self.memsz, self.align = pa, fsz, msz, al

    def pack(self):
        return struct.pack("<IIQQQQQQ", self.type, self.flags, self.offset, self.vaddr,
                           self.paddr, self.filesz, self.memsz, self.align)

    def copy(self):
        return Phdr(self.type, self.flags, self.offset, self.vaddr, self.paddr,
                    self.filesz, self.memsz, self.align)

    def __repr__(self):
        return (f"{PT_NAMES.get(self.type, hex(self.type))} off 0x{self.offset:x} va 0x{self.vaddr:x} "
                f"filesz 0x{self.filesz:x} memsz 0x{self.memsz:x}")


class Shdr:
    __slots__ = ("idx", "name", "type", "flags", "addr", "offset", "size", "link", "info",
                 "addralign", "entsize")

    def __init__(self, idx, name, fields):
        self.idx, self.name = idx, name
        (_, self.type, self.flags, self.addr, self.offset, self.size, self.link, self.info,
         self.addralign, self.entsize) = fields


class Elf:
    """Only as much as the transformation needs: the header, the program headers, the section
    headers by name, the dynamic array and the two symbol tables."""

    def __init__(self, path):
        self.path = path
        self.data = bytearray(open(path, "rb").read())
        d = self.data
        if bytes(d[:4]) != b"\x7fELF":
            die(f"{path}: not an ELF")
        if d[4] != 2 or d[5] != 1:
            die(f"{path}: not a little-endian 64-bit ELF")
        (self.e_type, self.e_machine, _, self.e_entry, self.e_phoff,
         self.e_shoff) = struct.unpack_from("<HHIQQQ", d, 16)
        (_, self.e_ehsize, self.e_phentsize, self.e_phnum, self.e_shentsize, self.e_shnum,
         self.e_shstrndx) = struct.unpack_from("<IHHHHHH", d, 0x30)
        self.phdrs = [Phdr(*struct.unpack_from("<IIQQQQQQ", d, self.e_phoff + i * self.e_phentsize))
                      for i in range(self.e_phnum)]
        raw = [struct.unpack_from("<IIQQQQIIQQ", d, self.e_shoff + i * self.e_shentsize)
               for i in range(self.e_shnum)]
        shstr = raw[self.e_shstrndx][4] if self.e_shnum else 0
        self.shdrs = [Shdr(i, self.cstr(shstr + r[0]), r) for i, r in enumerate(raw)]
        self.sections = {s.name: s for s in self.shdrs}
        self.dyn = self._dynamic()
        self.dynsym = self._symbols(".dynsym", ".dynstr")
        self.symtab = self._symbols(".symtab", ".strtab")

    def cstr(self, off):
        end = self.data.index(b"\0", off)
        return bytes(self.data[off:end]).decode("utf-8", "replace")

    def seg(self, t):
        return [p for p in self.phdrs if p.type == t]

    def one(self, t, what):
        s = self.seg(t)
        if len(s) != 1:
            die(f"{self.path}: expected exactly one {what}, found {len(s)}")
        return s[0]

    def _dynamic(self):
        p = self.one(PT_DYNAMIC, "PT_DYNAMIC")
        out = []
        for i in range(p.filesz // 16):
            t, v = struct.unpack_from("<QQ", self.data, p.offset + i * 16)
            if t == 0:
                break
            out.append((t, v))
        return out

    def dynval(self, tag, default=None):
        for t, v in self.dyn:
            if t == tag:
                return v
        return default

    def _symbols(self, tab, strtab):
        s, st = self.sections.get(tab), self.sections.get(strtab)
        if s is None or st is None:
            return []
        out = []
        for i in range(s.size // 24):
            nm, info, other, shndx, val, size = struct.unpack_from("<IBBHQQ", self.data,
                                                                   s.offset + i * 24)
            out.append(Sym(i, self.cstr(st.offset + nm), info, other, shndx, val, size))
        return out

    def file_offset(self, vaddr):
        for p in self.phdrs:
            if p.type == PT_LOAD and p.vaddr <= vaddr < p.vaddr + p.filesz:
                return p.offset + (vaddr - p.vaddr)
        die(f"{self.path}: vaddr 0x{vaddr:x} is in no loadable segment")


# --- the import tables, from orbsdk's own NID database (ORB-12, doc-18) ---------------------------

class Nids:
    """library -> module and NID -> the libraries that export it, read from one or more directories in
    nids/ format. AC5 is this class: the module an imported library belongs to is a fact in a database,
    not a name pattern, so libScePosix lands in libkernel where guessing from the library name puts it
    in libScePosix.

    A build may add a second directory for a library of its own — an executable's export library is in
    no database of Sony's, and a module importing from it still needs a module name. That is what
    `build --emit-import-db` writes and what makes an executable's exports importable at all."""

    def __init__(self, dbdirs):
        self.lib_module, self.lib_nids, self.names, self.lib_db = {}, {}, {}, {}
        for d in dbdirs:
            mods = db.read_all(d)
            if not mods:
                die(f"no NID database in {d}")
            for mname, mod in mods.items():
                for lib in mod["libraries"]:
                    ln = lib["library"]
                    if ln in self.lib_module:
                        # A local database may describe a library nids/ has never heard of; it may not
                        # rename one nids/ already places. Otherwise AC5's rule — the module an
                        # imported library belongs to is a fact in the database — would hold only
                        # until a build passed a second --nids.
                        die(f"library {ln} is in two databases: {self.lib_db[ln]} puts it in "
                            f"{self.lib_module[ln]} and {d} puts it in {mname}")
                    self.lib_module[ln], self.lib_db[ln] = mname, d
                    self.lib_nids[ln] = {s["nid"] for s in lib["symbols"]}
                    for s in lib["symbols"]:
                        self.names.setdefault(s["nid"], s["name"])

    def module_of(self, library):
        return self.lib_module.get(library)


def needed_libraries(elf):
    """The library each DT_NEEDED names. orbsdk's import stubs carry SONAME "<library>.so"
    (tools/orbis-nids.py stubs), so the library name is the stem."""
    strtab = elf.sections.get(".dynstr")
    if strtab is None:
        die(f"{elf.path}: no .dynstr")
    out = []
    for t, v in elf.dyn:
        if t == DT_NEEDED:
            name = elf.cstr(strtab.offset + v)
            out.append(name[:-3] if name.endswith(".so") else os.path.splitext(name)[0])
    return out


class Imports:
    """One import library per DT_NEEDED entry, one needed module per distinct module behind them.
    Ids are handed out in DT_NEEDED order from 1; 0 is the image's own module and export library."""

    def __init__(self, elf, nids):
        self.libraries = []          # [{name, id, module, nids}]
        self.modules = []            # [{name, id}]
        by_module = {}
        for lname in needed_libraries(elf):
            mname = nids.module_of(lname)
            if mname is None:
                die(f"{elf.path}: DT_NEEDED names library {lname}, which is in no module of any "
                    f"database given. A Sony library means nids/ is stale or the link is wrong; a "
                    f"library of your own means the image that publishes it must be built with "
                    f"--emit-import-db and that directory passed here as a second --nids")
            if mname not in by_module:
                by_module[mname] = {"name": mname, "id": len(self.modules) + 1}
                self.modules.append(by_module[mname])
            self.libraries.append({"name": lname, "id": len(self.libraries) + 1,
                                   "module": by_module[mname], "nids": nids.lib_nids[lname]})

    def resolve(self, name):
        """The library and module that export `name`, or (None, None). The first DT_NEEDED entry
        wins a tie, which is the order the linker itself resolved in."""
        n = nid(name)
        for lib in self.libraries:
            if n in lib["nids"]:
                return lib, lib["module"]
        return None, None


# --- the SCE dynamic image: string table, symbol table, hash, relocations, dynamic array ---------

class Strtab:
    def __init__(self):
        self.buf = bytearray(b"\0")
        self.off = {"": 0}

    def add(self, s):
        if s not in self.off:
            self.off[s] = len(self.buf)
            self.buf += s.encode() + b"\0"
        return self.off[s]


def sce_hash(nsym):
    """The hash table every image that has run carries: one bucket and one linear chain over every
    symbol. It is not a working ELF hash and the loader accepts it, which says the loader does not
    use it — measured on four console-verified images (doc-22 section 2)."""
    words = [1, nsym, 1] + [0] + list(range(2, nsym)) + [0]
    return struct.pack(f"<{len(words)}I", *words)


def build_symbols(elf, imports, exports, module_name, lib_name, is_module, original_filename,
                  allow_unresolved):
    """The SCE symbol table: the imports named `<nid>#<libid>#<modid>`, then the exports named
    against the image's own library 0 and module 0, then — for a module — the two entry-point names.

    Index 1 is a LOCAL/SECTION placeholder with no name and cannot be dropped: `index[0] = 1` maps
    the input's null symbol onto it.

    ⚠ AN OUTPUT INDEX IS A POSITION IN THIS TABLE, NOT THE INPUT INDEX PLUS ONE. `index` is filled
    below as `index[s.idx] = len(syms)` while only UNDEFINED imported symbols are appended, so the
    two coincide only when the input .dynsym happens to list nothing but imports, contiguously from
    1 - true of the g1smoke executable, false of any module that also exports. Measured on
    g1mod.elf: 1441 of 1558 mapped indices are not idx+1 (ORB-64)."""
    st = Strtab()
    for m in imports.modules:
        st.add(m["name"] + ".prx")
    for m in imports.modules:
        st.add(m["name"])
    # A library whose name is its module's is already interned; the 126 that are not (libScePosix in
    # libkernel, libSceLncUtil in libSceSystemService) land here, which is why AC5 needs nids/ and
    # not a name pattern.
    for lib in imports.libraries:
        st.add(lib["name"])
    if is_module or exports:
        st.add(lib_name)
    st.add(module_name)
    st.add(original_filename)

    syms = [(0, 0, 0, 0, 0, 0), (0, 0x03, 0, 0, 0, 0)]
    index = {}                      # input .dynsym index -> output symbol index
    index[0] = 1
    unresolved = []
    for s in elf.dynsym:
        if s.idx == 0 or s.defined or s.bind not in (1, 2):
            continue
        lib, mod = imports.resolve(s.name)
        if lib is None:
            unresolved.append(s.name)
            name = s.name
        else:
            name = f"{nid(s.name)}#{sce_id(lib['id'])}#{sce_id(mod['id'])}"
        index[s.idx] = len(syms)
        syms.append((st.add(name), s.info, 0, 0, 0, 0))
    if unresolved:
        # doc-15: the current link works around this with -Wl,-z,nodynamic-undefined-weak, which
        # keeps such a symbol out of .dynsym entirely. When one does reach here the image is still
        # written — the loader binds nothing to a plain name, so the symbol behaves as it did at
        # link time — but it is named, because a silently unbound import is a console run wasted.
        warn(f"{len(unresolved)} imported symbol(s) are in no library of the NID database and keep "
             f"their plain name: {' '.join(sorted(unresolved)[:8])}"
             f"{' ...' if len(unresolved) > 8 else ''}")
        if not allow_unresolved:
            die("pass --allow-unresolved to write the image anyway")

    by_name = {s.name: s for s in elf.dynsym if s.defined}
    for s in exports:
        name = f"{nid(s.name)}#{sce_id(0)}#{sce_id(0)}"
        if s.name in by_name:
            index.setdefault(by_name[s.name].idx, len(syms))
        syms.append((st.add(name), s.info, s.other, s.shndx, s.value, s.size))
    if is_module:
        # Two names the reference tool writes into every module: undefined, weak, and plain rather
        # than hashed, so nothing can bind to them, and in neither of the input's symbol tables. They
        # are reproduced because the module that ran on the console has them; doc-22 section 9.
        for extra in ("module_stop", "module_start"):
            syms.append((st.add(extra), 0x20, 0, 0, 0, 0))

    symtab = b"".join(struct.pack("<IBBHQQ", *s) for s in syms)
    return st, symtab, len(syms), index


def _reloc_named(elf):
    """The names of every .dynsym symbol some relocation refers to. Used by the export rule: a symbol
    a relocation names has to reach a table whatever its value is."""
    out = set()
    for base, size in ((elf.dynval(DT_JMPREL, 0), elf.dynval(DT_PLTRELSZ, 0)),
                       (elf.dynval(DT_RELA, 0), elf.dynval(DT_RELASZ, 0))):
        if not base or not size:
            continue
        off = elf.file_offset(base)
        for i in range(size // 24):
            _, r_info, _ = struct.unpack_from("<QQq", elf.data, off + i * 24)
            sym = r_info >> 32
            if sym and sym < len(elf.dynsym):
                out.add(elf.dynsym[sym].name)
    return out


def relocate(elf, base_vaddr, size, index):
    """A relocation table copied byte for byte with only the symbol index moved: the entries keep
    their offsets, types and addends, so the loader applies exactly what the linker computed."""
    out = bytearray()
    off = elf.file_offset(base_vaddr)
    for i in range(size // 24):
        r_off, r_info, r_add = struct.unpack_from("<QQq", elf.data, off + i * 24)
        sym, rtype = r_info >> 32, r_info & 0xFFFFFFFF
        new = index.get(sym)
        if new is None:
            die(f"{elf.path}: relocation {i} names .dynsym symbol {sym}, which is in neither the "
                f"import nor the export table")
        out += struct.pack("<QQq", r_off, (new << 32) | rtype, r_add)
    return bytes(out)


def build_dynamic(elf, off, imports, exports, module_name, lib_name, is_module, original_filename,
                  st, sizes):
    """The dynamic array, in the order measured in g1smoke.oelf and g1mod.oelf. The order is not
    arbitrary decoration: the loader reads the SCE offsets before it has a string table, so every
    offset tag must precede the tables it names."""
    t = []

    def add(tag, val):
        t.append((tag, val))

    add(DT_SCE_HASH, off["hash"])
    add(DT_SCE_HASHSZ, sizes["hash"])
    add(DT_SCE_STRTAB, off["strtab"])
    add(DT_SCE_STRSZ, sizes["strtab"])
    add(DT_SCE_SYMTAB, off["symtab"])
    add(DT_SCE_SYMTABSZ, sizes["symtab"])
    add(DT_SCE_SYMENT, 24)
    add(DT_SCE_RELA, off["rela"])
    add(DT_SCE_RELASZ, sizes["rela"])
    add(DT_SCE_RELAENT, 24)
    # ⚠ A virtual address, not an offset into PT_SCE_DYNLIBDATA — the only tag in the ladder that is.
    add(DT_SCE_PLTGOT, elf.dynval(DT_PLTGOT, 0))
    add(DT_SCE_JMPREL, off["jmprel"])
    add(DT_SCE_PLTRELSZ, sizes["jmprel"])
    add(DT_SCE_PLTREL, elf.dynval(DT_PLTREL, DT_RELA))

    add(DT_INIT_ARRAY, elf.dynval(DT_INIT_ARRAY, 0))
    add(DT_INIT_ARRAYSZ, elf.dynval(DT_INIT_ARRAYSZ, 0))
    if elf.dynval(DT_INIT) is not None:
        add(DT_INIT, elf.dynval(DT_INIT))
    add(DT_FINI_ARRAY, elf.dynval(DT_FINI_ARRAY, 0))
    add(DT_FINI_ARRAYSZ, elf.dynval(DT_FINI_ARRAYSZ, 0))
    if elf.dynval(DT_FINI) is not None:
        add(DT_FINI, elf.dynval(DT_FINI))
    add(DT_DEBUG, 0)
    if not is_module:
        # Measured in every executable the reference tool wrote and in none of its modules, on
        # images with no relocation against a read-only segment at all. Kept because the console
        # ran it; nothing observed depends on it.
        add(DT_TEXTREL, 0)
        add(DT_FLAGS, DF_TEXTREL)
    else:
        add(DT_FLAGS, 0)

    for m in imports.modules:
        add(DT_NEEDED, st.off[m["name"] + ".prx"])
    for m in imports.modules:
        add(DT_SCE_NEEDED_MODULE, (m["id"] << 48) | (1 << 40) | (1 << 32) | st.off[m["name"]])
    if exports or (is_module and lib_name):
        add(DT_SCE_EXPORT_LIB, (0 << 48) | (1 << 32) | st.off[lib_name])
        add(DT_SCE_EXPORT_LIB_ATTR, (0 << 48) | 0x1)
    for lib in imports.libraries:
        add(DT_SCE_IMPORT_LIB, (lib["id"] << 48) | (1 << 32) | st.off[lib["name"]])
        add(DT_SCE_IMPORT_LIB_ATTR, (lib["id"] << 48) | 0x9)
    add(DT_SCE_FINGERPRINT, 0)
    add(DT_SCE_ORIGINAL_FILENAME, st.off[original_filename])
    add(DT_SCE_MODULE_INFO, (0 << 48) | (1 << 40) | (1 << 32) | st.off[module_name])
    add(DT_SCE_MODULE_ATTR, 0)
    add(0, 0)
    return b"".join(struct.pack("<QQ", a, b) for a, b in t)


# --- the .elf to .oelf transformation ------------------------------------------------------------

def pick_exports(elf, mode, wanted):
    """The published set. `all` is what the reference tool did for a module — every GLOBAL or WEAK
    symbol of .symtab with a non-zero value — and is kept only so a module's image is unchanged.
    Everything else names its symbols, which is what ORB-26 AC6 needs: an executable publishes a
    chosen set, not whatever the link happened to leave behind."""
    if mode == "all":
        # ⚠ st_value == 0 is dropped, matching the reference tool - UNLESS A RELOCATION NAMES THE
        # SYMBOL, and that exception is not a nicety. The reference tool's rule silently drops a
        # symbol whose value is 0, which for a TLS symbol means the first object in the block and is
        # perfectly valid. That was harmless while a module was linked -pie, because lld then relaxed
        # every thread-local access to local-exec and no relocation named the symbol. Since ORB-62 a
        # module is linked -shared and carries DTPMOD64/DTPOFF64 relocations, which need their symbol
        # in a table - dropping __je_tsd_tls, at TLS offset 0, produced `relocation N names .dynsym
        # symbol M, which is in neither the import nor the export table`.
        #
        # Phrasing it as "referenced" rather than "is TLS" keeps two things at once: a module this SDK
        # builds exports what its relocations need, and a module linked the old way is still byte
        # identical to what the reference tool wrote, because there the symbol is referenced by
        # nothing. tests/orbis-elf/check.sh relies on both halves.
        named = _reloc_named(elf)
        return [s for s in elf.symtab
                if s.defined and s.bind in (1, 2) and (s.value != 0 or s.name in named)]
    by_name = {}
    for s in elf.symtab:
        if s.defined and s.bind in (1, 2):
            by_name.setdefault(s.name, s)
    out, missing = [], []
    for name in wanted:
        s = by_name.get(name)
        if s is None:
            missing.append(name)
        else:
            out.append(s)
    if missing:
        die(f"{elf.path} defines none of: {' '.join(missing)}")
    return out


def param_segment(elf, data_vaddr, data_offset, is_module):
    """The process or module parameter block. It begins the data segment on a page of its own
    (orbis.ld, doc-9), so its address is the segment's and its length is the size field it starts
    with — read rather than taken from the section, because the loader reads it the same way."""
    size, = struct.unpack_from("<Q", elf.data, data_offset)
    want = 0x18 if is_module else 0x50
    if size < want:
        die(f"{elf.path}: the {'module' if is_module else 'process'} parameter block at "
            f"0x{data_vaddr:x} says it is 0x{size:x} bytes, which is shorter than 0x{want:x}; "
            f"the image was not linked with orbsdk's crt")
    if is_module:
        magic, = struct.unpack_from("<I", elf.data, data_offset + 8)
        if magic != MODULEPARAM_MAGIC:
            die(f"{elf.path}: module parameter magic 0x{magic:x}, expected 0x{MODULEPARAM_MAGIC:x}")
    else:
        magic = bytes(elf.data[data_offset + 8:data_offset + 12])
        if magic != PROCPARAM_MAGIC:
            die(f"{elf.path}: process parameter magic {magic!r}, expected {PROCPARAM_MAGIC!r}")
    return size


def make_oelf(elf, is_module, module_name, lib_name, exports, original_filename, sdk_version,
              brand, imports, allow_unresolved):
    """Not a re-link. The section headers, the entry point, the code and the data are carried over
    byte for byte; what changes is the program header table, two bytes of the ELF header, the
    .dynamic section header, and a new file-only segment appended at the end."""
    if elf.e_type != ET_DYN:
        die(f"{elf.path}: e_type is 0x{elf.e_type:x}, not ET_DYN; link with -pie or -shared")
    if elf.e_machine != EM_X86_64:
        die(f"{elf.path}: not x86-64")

    text = elf.seg(PT_LOAD)
    relro = elf.one(PT_GNU_RELRO, "PT_GNU_RELRO")
    # ⚠ A MODULE HAS NO PT_INTERP AND AN EXECUTABLE MUST. Both used to have one, because both were
    # linked -pie and a PIE names an interpreter. Since ORB-62 a module is linked -shared, which is
    # what stops lld relaxing its thread-local accesses to local-exec, and lld writes no .interp for
    # a shared object - correctly, since a shared object has no interpreter to name, and there is no
    # flag that asks for one anyway. So this is required for an executable, where the second copy
    # below needs its length, and optional for a module.
    interps = elf.seg(PT_INTERP)
    if is_module:
        if len(interps) > 1:
            die(f"{elf.path}: {len(interps)} PT_INTERP segments in a module, expected 0 or 1")
        interp = interps[0] if interps else None
    else:
        interp = elf.one(PT_INTERP, "PT_INTERP")
    pltgot = elf.dynval(DT_PLTGOT)
    if pltgot is None:
        die(f"{elf.path}: no DT_PLTGOT")
    if len(text) != 3:
        die(f"{elf.path}: {len(text)} PT_LOAD segments, expected 3 (text, relro, data) from "
            f"sysroot/ldscripts/orbis.ld; see doc-9")

    # PT_SCE_RELRO swallows the page the GOT sits on, and the data segment starts after it. That
    # page is writable in the input and read-only here: the loader write-protects PT_SCE_RELRO after
    # it has applied the relocations, and the GOT must be inside it or every function pointer in the
    # image stays writable for the life of the process.
    relro_end = (pltgot & ~(PAGE - 1)) + PAGE
    load_text, load_relro, load_data = text
    if load_relro.vaddr != relro.vaddr or load_relro.filesz != relro.filesz:
        die(f"{elf.path}: the second PT_LOAD is not PT_GNU_RELRO's range; the link is not "
            f"sysroot/ldscripts/orbis.ld's")
    if not load_data.vaddr <= pltgot < load_data.vaddr + load_data.filesz:
        die(f"{elf.path}: DT_PLTGOT 0x{pltgot:x} is not in the data segment")
    shift = relro_end - load_data.vaddr
    if shift <= 0 or shift % PAGE:
        die(f"{elf.path}: the GOT page is not a whole page ahead of the data segment")

    # memsz = filesz + align(.bss, 16), measured by sweeping .bss's size through a rebuild: the
    # input's own p_memsz is not used, and the sixteen is real — the value steps by 16, not by 1.
    bss = 0
    for s in elf.shdrs:
        if (s.type == SHT_NOBITS and s.flags & SHF_ALLOC and not s.flags & SHF_TLS
                and load_data.vaddr <= s.addr < load_data.vaddr + load_data.memsz):
            bss += s.size

    out_text = load_text.copy()
    out_text.filesz = out_text.memsz = align(load_text.filesz, PAGE)
    out_relro = Phdr(PT_SCE_RELRO, 0x4, relro.offset, relro.vaddr, relro.paddr,
                     relro_end - relro.vaddr, relro_end - relro.vaddr, PAGE)
    out_data = load_data.copy()
    out_data.offset += shift
    out_data.vaddr += shift
    out_data.paddr += shift
    out_data.filesz -= shift
    out_data.memsz = out_data.filesz + align(bss, 16)

    param_size = param_segment(elf, out_data.vaddr, out_data.offset, is_module)
    if sdk_version is not None:
        struct.pack_into("<I", elf.data, out_data.offset + 16, sdk_version)
    out_param = Phdr(PT_SCE_MODULEPARAM if is_module else PT_SCE_PROCPARAM, 0x4,
                     out_data.offset, out_data.vaddr, out_data.paddr, param_size, param_size, 8)

    # --- PT_SCE_DYNLIBDATA: brand, strtab, symtab, jmprel, rela, hash, then PT_DYNAMIC itself -----
    st, symtab, nsym, index = build_symbols(elf, imports, exports, module_name, lib_name,
                                            is_module, original_filename, allow_unresolved)
    hashtab = sce_hash(nsym)
    jmprel = relocate(elf, elf.dynval(DT_JMPREL, 0), elf.dynval(DT_PLTRELSZ, 0), index)
    rela = relocate(elf, elf.dynval(DT_RELA, 0), elf.dynval(DT_RELASZ, 0), index)

    off, cur = {}, 0
    blob = bytearray(brand)
    cur = len(brand)
    for name, payload, al in (("strtab", bytes(st.buf), 1), ("symtab", symtab, 8),
                              ("jmprel", jmprel, 8), ("rela", rela, 8), ("hash", hashtab, 8)):
        cur = align(cur, al)
        blob += b"\0" * (cur - len(blob))
        off[name] = cur
        blob += payload
        cur += len(payload)
    sizes = {"strtab": len(st.buf), "symtab": len(symtab), "jmprel": len(jmprel),
             "rela": len(rela), "hash": len(hashtab)}

    # PT_DYNAMIC lives inside PT_SCE_DYNLIBDATA, and its p_vaddr is its p_offset — a number that is
    # no address in the image. The loader reads the dynamic array from the file, not from memory.
    dyn_rel = align(cur, 16)
    dynlib_offset = len(elf.data)
    dynamic = build_dynamic(elf, off, imports, exports, module_name, lib_name, is_module,
                            original_filename, st, sizes)
    dyn_off = dynlib_offset + dyn_rel
    blob += b"\0" * (dyn_rel - len(blob))
    blob += dynamic

    out_dynamic = Phdr(PT_DYNAMIC, 0x6, dyn_off, dyn_off, dyn_off, len(dynamic), len(dynamic), 8)
    out_dynlib = Phdr(PT_SCE_DYNLIBDATA, 0x4, dynlib_offset, 0, 0, len(blob), 0, 0x10)

    phdrs = [out_text, out_relro, out_data, out_param, out_dynamic]
    if interp is not None:
        phdrs.append(interp.copy())
    if not is_module:
        # ⚠ A second PT_INTERP that points at the first byte of the text segment, so it does not
        # name an interpreter at all. Every executable the reference tool wrote has it and those
        # images have run; an image without it has never been on the console, so it stays. It is
        # the one place this tool copies a shape it cannot explain.
        phdrs.append(Phdr(PT_INTERP, 0x4, load_text.offset, load_text.vaddr, load_text.paddr,
                          interp.filesz, interp.memsz, 1))
    phdrs += [p.copy() for p in elf.seg(PT_TLS)]
    phdrs += [p.copy() for p in elf.seg(PT_GNU_EH_FRAME)]
    phdrs.append(out_dynlib)

    out = bytearray(elf.data)
    out[EI_ABIVERSION] = SCE_ABIVERSION
    struct.pack_into("<H", out, 16, ET_SCE_DYNAMIC if is_module else ET_SCE_EXEC_ASLR)
    struct.pack_into("<H", out, 0x38, len(phdrs))
    need = elf.e_phoff + len(phdrs) * elf.e_phentsize
    first = min(p.offset for p in elf.phdrs if p.type == PT_LOAD)
    if need > first:
        die(f"{elf.path}: {len(phdrs)} program headers do not fit before the first segment at "
            f"0x{first:x}")
    for i, p in enumerate(phdrs):
        out[elf.e_phoff + i * elf.e_phentsize:
            elf.e_phoff + (i + 1) * elf.e_phentsize] = p.pack()
    # The .dynamic section header follows its segment out of the image and into the new blob;
    # llvm-readelf reads the section table, so leaving it behind makes every tool disagree.
    sd = elf.sections.get(".dynamic")
    if sd is not None:
        base = elf.e_shoff + sd.idx * elf.e_shentsize
        struct.pack_into("<QQQ", out, base + 0x10, dyn_off, dyn_off, len(dynamic))
    out += blob
    return bytes(out)


# --- the SELF container --------------------------------------------------------------------------

def block_table_size(filesz):
    """One 8-byte entry per 0x1000 block, rounded to 0x20. Every byte of every block table is zero:
    the image is fake-signed and nothing on a jailbroken console checks them."""
    return align(((filesz + 0xFFF) // 0x1000) * 8, 0x20)


def make_self(oelf, paid):
    phoff, = struct.unpack_from("<Q", oelf, 0x20)
    phentsize, phnum = struct.unpack_from("<HH", oelf, 0x36)
    ehsize, = struct.unpack_from("<H", oelf, 0x34)
    phdrs = [Phdr(*struct.unpack_from("<IIQQQQQQ", oelf, phoff + i * phentsize))
             for i in range(phnum)]
    mapped = [(i, p) for i, p in enumerate(phdrs)
              if p.type in (PT_LOAD, PT_SCE_RELRO, PT_SCE_DYNLIBDATA)]
    num_entries = 2 * len(mapped)

    head = 0x20 + num_entries * 32
    embedded = oelf[:ehsize + phnum * phentsize]
    x = align(head + len(embedded), 16)
    header_size = x + 0x40 + 0x30
    meta_size = 0x50 * (num_entries + 1) + 0x100

    entries, blobs, pads = [], [], []
    cur = header_size + meta_size
    for k, (pi, p) in enumerate(mapped):
        table = block_table_size(p.filesz)
        # Every entry starts on 16. Only one boundary in the two reference images needed the padding
        # — g1mod.prx's last block table, eight bytes after a 0x34b8 data segment — which is exactly
        # the kind of thing that is invisible until a byte comparison fails.
        # props, both spellings measured (doc-22 sections 3 and 9): a BLOCK TABLE entry is
        # (id << 20) | 0x10004 and a DATA entry is (program header index << 20) | 0x2804, where
        # 0x4 means signed and 0x800 blocked. A block table's id is the table index of the data
        # entry it serves, which is why it is 2k+1 while the data entry carries the phdr index.
        # tests/orbis-elf/check.sh asserts both masks.
        for payload, props, size in ((b"\0" * table, ((2 * k + 1) << 20) | 0x10004, table),
                                     (oelf[p.offset:p.offset + p.filesz],
                                      (pi << 20) | 0x2804, p.filesz)):
            pad = align(cur, 16) - cur
            pads.append(b"\0" * pad)
            cur += pad
            entries.append((props, cur, size, size))
            blobs.append(payload)
            cur += size

    # The SELF header, field by field, read off console-verified images (doc-22 section 3):
    # +0x04 version 0, +0x05 mode 1, +0x06 endian 1, +0x07 attributes 0x12, +0x08 key_type 0x101,
    # +0x10 the total file size, +0x1a flags 0x22. Every one of them is constant across the
    # reference images; tests/orbis-elf/check.sh calls them "what the console-verified images carry"
    # and would catch a change.
    out = bytearray(header_size + meta_size)
    struct.pack_into("<IBBBBIHH", out, 0, SELF_MAGIC, 0, 1, 1, 0x12, 0x101, header_size, meta_size)
    struct.pack_into("<Q", out, 0x10, cur)
    struct.pack_into("<HH", out, 0x18, num_entries, 0x22)
    for i, e in enumerate(entries):
        struct.pack_into("<QQQQ", out, 0x20 + i * 32, *e)
    out[head:head + len(embedded)] = embedded
    struct.pack_into("<QQQQ", out, x, paid, 1, 0, 0)
    out[x + 32:x + 64] = hashlib.sha256(oelf).digest()
    struct.pack_into("<I", out, x + 64, 3)
    # The whole metadata area is zero but for this one word, in the last of its num_entries+1 blocks
    # of 0x50. ⚠ "0x50*num_entries + 0x30" AND "meta_size - 0x120" ARE THE SAME EXPRESSION, not two
    # candidates waiting on a counter-example: meta_size is 0x50*(num_entries+1) + 0x100, so the
    # second reduces to the first for every num_entries. Only a different meta_size formula could
    # tell them apart, and the form below is the one that says what it means (ORB-64).
    struct.pack_into("<I", out, header_size + 0x50 * num_entries + 0x30, 0x00010000)
    for pad, b in zip(pads, blobs):
        out += pad + b
    if len(out) != cur:
        die(f"internal: SELF is 0x{len(out):x} bytes, the header says 0x{cur:x}")
    return bytes(out)


def emit_import_db(outdir, module_name, lib_name, exports, source):
    """Write what this image publishes as a one-module database in nids/ format, so the other side of
    the link can be generated rather than restated: `orbis-nids.py stubs` makes the import stub a
    module links against, and `build --nids` on that module reads the same file for the library's
    module name. One list, both sides, nothing to keep in step by hand (ORB-26 AC6)."""
    types = {2: "function", 1: "object", 6: "tls"}
    syms = []
    for s in exports:
        t = types.get(s.info & 0xF)
        if t is None:
            die(f"{source}: exported symbol {s.name} has type {s.info & 0xF}, which has no import "
                f"stub; export a function, an object or a thread-local")
        ent = {"name": s.name, "nid": nid(s.name), "type": t}
        if t != "function":
            ent["size"] = s.size
        syms.append(ent)
    syms.sort(key=lambda e: (e["name"], e["nid"]))
    mod = {"module": module_name, "file": os.path.basename(source), "firmware": "", "version": [1, 1],
           "source": f"the export list of {os.path.basename(source)}",
           "libraries": [{"library": lib_name, "version": 1, "exported": len(syms),
                          "named": len(syms), "symbols": syms}]}
    os.makedirs(outdir, exist_ok=True)
    path = os.path.join(outdir, module_name + ".yaml")
    db.write(path, mod, [
        f"orbsdk import database: what {os.path.basename(source)} publishes as library {lib_name} of",
        f"module {module_name}. Generated by tools/orbis-elf.py build --emit-import-db; do not edit.",
        "It is not Sony's: nothing here came from a console. Licence: this repository's.",
    ])
    return path


# --- build --------------------------------------------------------------------------------------

def cmd_build(a):
    is_module = a.prx is not None
    elf = Elf(a.input)
    nids = Nids(a.nids)
    imports = Imports(elf, nids)

    stem = os.path.splitext(os.path.basename(a.input))[0]
    module_name = a.module_name or stem
    lib_name = a.lib_name or module_name
    # The basename, never the path the command line gave. g1smoke.oelf records an absolute path
    # through a developer's home directory, which ends up inside every shipped eboot.
    original = a.original_filename or os.path.basename(a.input)

    wanted = list(a.export)
    if a.export_list:
        with open(a.export_list) as f:
            wanted += [ln.split("#")[0].strip() for ln in f]
        wanted = [w for w in wanted if w]
    mode = "all" if (a.export_all or (is_module and not wanted and not a.no_export)) else "list"
    exports = pick_exports(elf, mode, wanted) if (mode == "all" or wanted) else []

    oelf = make_oelf(elf, is_module, module_name, lib_name, exports, original, a.sdk_version,
                     a.brand.encode().ljust(0x18, b"\0")[:0x18], imports, a.allow_unresolved)
    with open(a.oelf, "wb") as f:
        f.write(oelf)
    out = a.prx if is_module else a.eboot
    with open(out, "wb") as f:
        f.write(make_self(oelf, a.paid))
    print(f"oelf     {a.oelf} ({len(oelf)} bytes), {len(imports.libraries)} import "
          f"libraries in {len(imports.modules)} modules, {len(exports)} exported symbols")
    print(f"self     {out} ({os.path.getsize(out)} bytes), paid 0x{a.paid:x}")
    if a.emit_import_db:
        if not exports:
            die("--emit-import-db has nothing to describe: this image publishes no symbols")
        p = emit_import_db(a.emit_import_db, module_name, lib_name, exports, a.input)
        print(f"db       {p}: library {lib_name} of module {module_name}, {len(exports)} symbols")
    return 0


# --- dump: what readoelf printed -----------------------------------------------------------------

def load_image(path):
    """The bytes to parse as an ELF. A SELF carries only the ELF header and the program headers
    inline, with the segment data behind a block table each, so it is reassembled here at the
    offsets its own program headers give — which is also the check that they agree."""
    d = open(path, "rb").read()
    if d[:4] == b"\x7fELF":
        return d, None
    magic, = struct.unpack_from("<I", d, 0)
    if magic != SELF_MAGIC:
        die(f"{path}: neither an ELF nor a SELF (magic 0x{magic:x})")
    header_size, meta_size = struct.unpack_from("<HH", d, 0xC)
    num_entries, = struct.unpack_from("<H", d, 0x18)
    table = [struct.unpack_from("<QQQQ", d, 0x20 + i * 32) for i in range(num_entries)]
    head = 0x20 + num_entries * 32
    phoff, = struct.unpack_from("<Q", d, head + 0x20)
    phentsize, phnum = struct.unpack_from("<HH", d, head + 0x36)
    ehsize, = struct.unpack_from("<H", d, head + 0x34)
    img = bytearray(d[head:head + ehsize + phnum * phentsize])
    for i in range(phnum):
        t, fl, off, va, pa, fsz, msz, al = struct.unpack_from("<IIQQQQQQ", img, phoff + i * phentsize)
        if t not in (PT_LOAD, PT_SCE_RELRO, PT_SCE_DYNLIBDATA):
            continue
        src = next((e for e in table if (e[0] >> 20) & 0xFFF == i and e[0] & 0x2804 == 0x2804), None)
        if src is None:
            die(f"{path}: no segment-table entry for program header {i}")
        if len(img) < off + fsz:
            img += b"\0" * (off + fsz - len(img))
        img[off:off + fsz] = d[src[1]:src[1] + src[2]]
    return bytes(img), {"header_size": header_size, "meta_size": meta_size, "table": table,
                        "file_size": struct.unpack_from("<Q", d, 0x10)[0], "len": len(d)}


def cmd_dump(a):
    nids = Nids(a.nids) if all(os.path.isdir(d) for d in a.nids) else None
    for path in a.files:
        img, container = load_image(path)
        print(f"# {path}")
        if container:
            print(f"  SELF        header_size 0x{container['header_size']:x} "
                  f"meta_size 0x{container['meta_size']:x} file_size 0x{container['file_size']:x} "
                  f"({'consistent' if container['file_size'] == container['len'] else 'WRONG'}), "
                  f"{len(container['table'])} segment-table entries")
        e_type, = struct.unpack_from("<H", img, 16)
        phoff, = struct.unpack_from("<Q", img, 0x20)
        phentsize, phnum = struct.unpack_from("<HH", img, 0x36)
        kind = {ET_SCE_EXEC_ASLR: "ET_SCE_EXEC_ASLR", ET_SCE_DYNAMIC: "ET_SCE_DYNAMIC",
                ET_DYN: "ET_DYN"}.get(e_type, hex(e_type))
        print(f"  e_type      {kind}   abiversion {img[EI_ABIVERSION]}")
        for i in range(phnum):
            t, fl, off, va, pa, fsz, msz, al = struct.unpack_from("<IIQQQQQQ", img,
                                                                  phoff + i * phentsize)
            print(f"  [{i:2}] {PT_NAMES.get(t, hex(t)):18} flags 0x{fl:x} off 0x{off:<8x} "
                  f"vaddr 0x{va:<8x} filesz 0x{fsz:<8x} memsz 0x{msz:<8x} align 0x{al:x}")
        dyn = [struct.unpack_from("<IIQQQQQQ", img, phoff + i * phentsize) for i in range(phnum)]
        dp = [p for p in dyn if p[0] == PT_DYNAMIC]
        lp = [p for p in dyn if p[0] == PT_SCE_DYNLIBDATA]
        if not dp or not lp:
            print("  (no PT_DYNAMIC or PT_SCE_DYNLIBDATA: not a Sony image)")
            continue
        base = lp[0][2]
        tags = []
        for i in range(dp[0][5] // 16):
            t, v = struct.unpack_from("<QQ", img, dp[0][2] + i * 16)
            if t == 0:
                break
            tags.append((t, v))
        first = {}
        for t, v in tags:
            first.setdefault(t, v)
        stroff = base + first[DT_SCE_STRTAB]

        def s(o):
            return img[stroff + o:img.index(b"\0", stroff + o)].decode("utf-8", "replace")

        print(f"  brand       {bytes(img[base:base + 0x18]).rstrip(chr(0).encode())!r}")
        for t, v in tags:
            name = DT_NAMES.get(t, hex(t))
            extra = ""
            if t in (DT_NEEDED, DT_SCE_ORIGINAL_FILENAME):
                extra = f'  "{s(v)}"'
            elif t in (DT_SCE_MODULE_INFO, DT_SCE_NEEDED_MODULE):
                extra = f'  {s(v & 0xFFFFFFFF)} v{(v >> 40) & 0xFF}.{(v >> 32) & 0xFF} id {v >> 48}'
            elif t in (DT_SCE_EXPORT_LIB, DT_SCE_IMPORT_LIB):
                extra = f'  {s(v & 0xFFFFFFFF)} version {(v >> 32) & 0xFFFF} id {v >> 48}'
            elif t in (DT_SCE_EXPORT_LIB_ATTR, DT_SCE_IMPORT_LIB_ATTR):
                extra = f'  id {v >> 48} attr 0x{v & 0xFFFFFFFF:x}'
            print(f"  {name:26} 0x{v:x}{extra}")
        if a.short:
            continue
        sce = _sceelf(path, img)
        print(f"  module      {sce.module}")
        print(f"  needed      {' '.join(sce.needed)}")
        print(f"  export libs {sorted((k, v['name']) for k, v in sce.export_libs.items())}")
        print(f"  import libs {sorted((k, v['name']) for k, v in sce.import_libs.items())}")
        for sym in sce.symbols:
            n = nids.names.get(sym["nid"], "") if nids else ""
            kind = "export" if sym["defined"] else "import"
            print(f"  {kind}  {sym['nid']}  {sym['mod'] or '?'}\t{sym['lib'] or '?'}\t"
                  f"{STB.get(sym['bind'], sym['bind'])}\t{sym['type']}\t{n}")
        # sceelf.py only reports `<nid>#<lib>#<mod>` names, so a symbol the writer could not place in
        # any library — the one kind nothing on the console can ever bind to — would otherwise be
        # missing from this listing rather than shouted about.
        symoff, symsz = base + first[DT_SCE_SYMTAB], first[DT_SCE_SYMTABSZ]
        plain = []
        for k in range(symsz // 24):
            nm, info, other, shndx, val, size = struct.unpack_from("<IBBHQQ", img, symoff + k * 24)
            name = s(nm)
            if name and "#" not in name:
                plain.append(f"{name} ({'defined' if shndx else 'undefined'})")
        print(f"  {len(sce.exports())} exported, {len(sce.imports())} imported"
              + (f", {len(plain)} with a plain name nothing can bind to: {' '.join(plain)}"
                 if plain else ""))
    return 0


def _sceelf(path, img):
    """orbsdk's own reader (tools/nids/sceelf.py, ORB-12) on the bytes, whether they came from a
    file or out of a SELF."""
    import tempfile
    if img == open(path, "rb").read():
        return SceElf(path)
    with tempfile.NamedTemporaryFile(suffix=".oelf", delete=False) as f:
        f.write(img)
        tmp = f.name
    try:
        return SceElf(tmp)
    finally:
        os.unlink(tmp)


# --- gp4: the project file PkgTool.Core reads ----------------------------------------------------

GP4_HEAD = """<?xml version="1.0"?>
<psproject xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" fmt="gp4" version="1000">
\t<volume>
\t\t<volume_type>{volume_type}</volume_type>
\t\t<volume_id>PS4VOLUME</volume_id>
\t\t<volume_ts>{ts}</volume_ts>
\t\t<package content_id="{content_id}" passcode="{passcode}"
\t\t\tstorage_type="{storage_type}" app_type="{app_type}" />
\t\t<chunk_info chunk_count="1" scenario_count="1">
\t\t\t<chunks>
\t\t\t\t<chunk id="0" layer_no="0" label="Chunk #0" />
\t\t\t</chunks>
\t\t\t<scenarios default_id="0">
\t\t\t\t<scenario id="0" type="sp" initial_chunk_count="1" label="Scenario #0">0</scenario>
\t\t\t</scenarios>
\t\t</chunk_info>
\t</volume>
"""


def gp4_rootdir(paths):
    """Every ancestor directory of every file, as a tree. PkgTool.Core resolves each file against
    this and fails with "Sequence contains no elements" on a file in a directory nobody declared —
    which is why tools/make-pkg.sh used to rewrite what the Go tool emitted (doc-12). Emitting it
    from the file list is the whole fix."""
    dirs = set()
    for p in paths:
        parts = p.split("/")[:-1]
        for i in range(len(parts)):
            dirs.add("/".join(parts[:i + 1]))
    order = sorted(dirs)
    parent = {d for d in order for o in order if o.startswith(d + "/")}
    lines, stack = [], []
    for d in order:
        while stack and not d.startswith(stack[-1] + "/"):
            lines.append("\t" * (len(stack) + 1) + "</dir>")
            stack.pop()
        name = d.split("/")[-1]
        if d in parent:
            stack.append(d)
            lines.append("\t" * (len(stack) + 1) + f'<dir targ_name="{name}">')
        else:
            lines.append("\t" * (len(stack) + 2) + f'<dir targ_name="{name}" />')
    while stack:
        lines.append("\t" * (len(stack) + 1) + "</dir>")
        stack.pop()
    return lines


def cmd_gp4(a):
    files = []
    for spec in a.file:
        targ, _, orig = spec.partition("=")
        files.append((targ, orig or targ))
    if not files:
        die("gp4 needs at least one --file")
    body = [GP4_HEAD.format(volume_type=a.volume_type, ts=a.timestamp or
                            time.strftime("%Y-%m-%d %H:%M:%S"), content_id=a.content_id,
                            passcode=a.passcode, storage_type=a.storage_type, app_type=a.app_type)]
    body.append('\t<files img_no="0">\n')
    for targ, orig in files:
        body.append(f'\t\t<file targ_path="{targ}" orig_path="{orig}" />\n')
    body.append("\t</files>\n\t<rootdir>\n")
    rd = gp4_rootdir([t for t, _ in files])
    if rd:
        body.append("\n".join(rd) + "\n")
    body.append("\t</rootdir>\n</psproject>\n")
    text = "".join(body)
    if a.out == "-":
        sys.stdout.write(text)
    else:
        with open(a.out, "w") as f:
            f.write(text)
        print(f"gp4      {a.out} ({len(files)} files)")
    return 0


# --- sfo: sce_sys/param.sfo --------------------------------------------------------------------------
# The layout and every rule below were measured off PkgTool.Core's output; doc-28. Where that tool
# stored a wrong value and exited 0, this refuses instead (doc-28 section 4).

SFO_MAGIC = b"\0PSF"
SFO_VERSION = 0x00000101
SFO_FMT = {"Utf8": 0x0204, "Integer": 0x0404}
SFO_KEY = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_")


def sfo_int(text):
    """A signed 32-bit value, decimal or 0x hex; anything else, or out of range, is None."""
    s = text
    if s[:2] in ("0x", "0X"):
        digits, base = s[2:], 16
    else:
        digits, base = (s[1:] if s[:1] == "-" else s), 10
    ok = "0123456789abcdefABCDEF" if base == 16 else "0123456789"
    if not digits or any(c not in ok for c in digits):
        return None
    v = int(s, 0 if base == 16 else 10)
    # Hex above 0x7fffffff is refused rather than wrapped to a negative: unmeasured (doc-28 section 7).
    return v if -0x80000000 <= v <= 0x7FFFFFFF else None


def sfo_entries(words):
    """KEY TYPE MAXSIZE VALUE groups to {key: (fmt, length, maxsize, data)}; the last set wins."""
    if len(words) % 4:
        die(f"sfo takes KEY TYPE MAXSIZE VALUE in groups of four; got {len(words)} words")
    out = {}
    for i in range(0, len(words), 4):
        key, typ, maxs, val = words[i:i + 4]
        what = f"sfo entry {key!r}"
        if not key or any(c not in SFO_KEY for c in key):
            die(f"{what}: a key is letters, digits and _ only")
        if typ not in SFO_FMT:
            die(f"{what}: type {typ!r} is neither Utf8 nor Integer")
        if not maxs.isdigit() or not maxs.isascii() or int(maxs) == 0:
            die(f"{what}: maxsize {maxs!r} is not a positive decimal number")
        size = int(maxs)
        if typ == "Integer":
            if size != 4:
                die(f"{what}: an Integer's maxsize is 4, not {size}")
            v = sfo_int(val)
            if v is None:
                die(f"{what}: {val!r} is not a signed 32-bit integer (decimal, or 0x hex up to "
                    f"0x7fffffff)")
            out[key] = (SFO_FMT[typ], 4, 4, struct.pack("<i", v))
        else:
            # The bytes the caller passed, whatever the locale made of them.
            raw = os.fsencode(val)
            try:
                raw.decode("utf-8")
            except UnicodeDecodeError:
                die(f"{what}: the value is not valid UTF-8")
            if len(raw) + 1 > size:
                die(f"{what}: {len(raw)} bytes plus the NUL do not fit in maxsize {size}")
            out[key] = (SFO_FMT[typ], len(raw) + 1, size, raw + b"\0" * (size - len(raw)))
    return out


def sfo_bytes(entries):
    keys = sorted(entries, key=lambda k: k.encode("ascii"))   # ordinal, doc-28 section 3
    index, keytab, data = [], b"", b""
    for k in keys:
        fmt, length, size, blob = entries[k]
        index.append(struct.pack("<HHIII", len(keytab), fmt, length, size, len(data)))
        keytab += k.encode("ascii") + b"\0"
        data += blob
    if len(keytab) > 0xFFFF:
        die("sfo: the key table does not fit a 16-bit offset")
    key_off = 20 + 16 * len(keys)
    data_off = align(key_off + len(keytab), 4)
    head = SFO_MAGIC + struct.pack("<IIII", SFO_VERSION, key_off, data_off, len(keys))
    return head + b"".join(index) + keytab.ljust(data_off - key_off, b"\0") + data


def cmd_sfo(a):
    words = a.entries[1:] if a.entries[:1] == ["--"] else a.entries
    blob = sfo_bytes(sfo_entries(words))
    # Nothing is written until every entry is accepted, and then all at once.
    tmp = f"{a.out}.tmp{os.getpid()}"
    try:
        with open(tmp, "wb") as f:
            f.write(blob)
        os.replace(tmp, a.out)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    print(f"sfo      {a.out} ({len(words) // 4} set, {len(blob)} bytes)")
    return 0


# --- the command line ----------------------------------------------------------------------------

def default_nids():
    """One expression for both layouts: <checkout>/nids beside <checkout>/tools, and
    <root>/share/orbsdk/nids beside <root>/share/orbsdk/tools in an installed SDK."""
    return os.path.normpath(os.path.join(_HERE, "..", "nids"))


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build", help="a linked .elf to an .oelf and a fake-signed SELF")
    b.add_argument("input")
    b.add_argument("--oelf", required=True)
    b.add_argument("--eboot", help="write an executable's SELF here (eboot.bin)")
    b.add_argument("--prx", "--lib", dest="prx", help="write a module's SELF here (.prx)")
    b.add_argument("--paid", type=lambda s: int(s, 0), default=DEFAULT_PAID)
    b.add_argument("--module-name", help="DT_SCE_MODULE_INFO's name (default: the input's stem)")
    b.add_argument("--lib-name", help="DT_SCE_EXPORT_LIB's name (default: the module name)")
    b.add_argument("--export", action="append", default=[],
                   help="publish this symbol; repeatable. Turns on an export library for an "
                        "executable too (ORB-26 AC6)")
    b.add_argument("--export-list", help="a file of symbol names to publish, one per line, # a comment")
    b.add_argument("--export-all", action="store_true",
                   help="publish every defined GLOBAL/WEAK symbol of .symtab (a module's default, "
                        "and what create-fself did)")
    b.add_argument("--no-export", action="store_true", help="publish nothing, not even for a module")
    b.add_argument("--nids", action="append", default=[],
                   help="a directory in nids/ format; repeatable. Without it, the database beside "
                        "this script. A second one describes a library nids/ does not have, such as "
                        "an executable's export library (ORB-26 AC6)")
    b.add_argument("--emit-import-db", metavar="DIR",
                   help="write what this image publishes as a one-module database in DIR, for "
                        "`orbis-nids.py stubs` and for the importing side's --nids")
    b.add_argument("--sdk-version", type=lambda s: int(s, 0), default=None,
                   help=f"overwrite the parameter block's SDK version (the crt writes "
                        f"0x{DEFAULT_SDK_VERSION:08x} itself, so this is normally left alone)")
    b.add_argument("--original-filename",
                   help="DT_SCE_ORIGINAL_FILENAME (default: the input's basename)")
    b.add_argument("--brand", default=BRAND.rstrip(b"\0").decode(),
                   help="the 24-byte vendor string at the start of PT_SCE_DYNLIBDATA")
    b.add_argument("--allow-unresolved", action="store_true",
                   help="write the image even if an imported symbol is in no known library")
    b.set_defaults(fn=cmd_build)

    d = sub.add_parser("dump", help="SCE tags, module and library tables and symbols (was readoelf)")
    d.add_argument("files", nargs="+")
    d.add_argument("--nids", action="append", default=[])
    d.add_argument("--short", action="store_true", help="tags and segments only, no symbols")
    d.set_defaults(fn=cmd_dump)

    g = sub.add_parser("gp4", help="the .gp4 project file (was create-gp4)")
    g.add_argument("--out", required=True, help="- for stdout")
    g.add_argument("--content-id", required=True)
    g.add_argument("--file", action="append", default=[],
                   help="a path in the package, or targ=orig when they differ; repeatable")
    g.add_argument("--volume-type", default="pkg_ps4_app")
    g.add_argument("--passcode", default="0" * 32)
    g.add_argument("--storage-type", default="digital50")
    g.add_argument("--app-type", default="full")
    g.add_argument("--timestamp", help="volume_ts (default: now), for a reproducible .gp4")
    g.set_defaults(fn=cmd_gp4)

    s = sub.add_parser("sfo", help="sce_sys/param.sfo (was PkgTool.Core sfo_new + sfo_setentry)")
    s.add_argument("--out", required=True)
    # REMAINDER, so a value that starts with '-' (a title, an Integer's -1) is never read as an option.
    s.add_argument("entries", nargs=argparse.REMAINDER, metavar="-- KEY TYPE MAXSIZE VALUE ...",
                   help="one group per entry; TYPE is Utf8 or Integer; a key set twice keeps the last")
    s.set_defaults(fn=cmd_sfo)

    a = p.parse_args()
    if getattr(a, "nids", None) == []:
        a.nids = [default_nids()]
    if a.cmd == "build":
        if bool(a.eboot) == bool(a.prx):
            p.error("exactly one of --eboot (an executable) and --prx (a module)")
        if a.export_all and a.no_export:
            p.error("--export-all and --no-export are contradictory")
    sys.exit(a.fn(a) or 0)


if __name__ == "__main__":
    main()

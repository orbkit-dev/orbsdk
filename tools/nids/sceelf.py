# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Read the Sony dynamic section of a PS4 or PS5 ELF: a decrypted system module (.sprx) or an OELF
written by tools/orbis-elf.py. Written from the public description of the SCE dynamic tags; see
doc-18, and doc-30 for the PS5's."""

import struct

PT_LOAD = 1
PT_DYNAMIC = 2
PT_SCE_DYNLIBDATA = 0x61000000
PT_SCE_PROCPARAM = 0x61000001
PT_SCE_MODULEPARAM = 0x61000002

DT_NEEDED = 1
DT_STRTAB = 5
DT_SYMTAB = 6
DT_STRSZ = 10
DT_SONAME = 14
DT_SCE_SYMTABSZ = 0x6100003F  # both formats

# The tags that differ between the formats. On the PS4 the table tags hold offsets into
# PT_SCE_DYNLIBDATA; on the PS5 they are ELF's own and hold addresses in a PT_LOAD.
PS4 = {"strtab": 0x61000035, "strsz": 0x61000037, "symtab": 0x61000039,
       "filename": 0x61000009, "module": 0x6100000D, "needed_module": 0x6100000F,
       "export_lib": 0x61000013, "import_lib": 0x61000015}
PS5 = {"strtab": DT_STRTAB, "strsz": DT_STRSZ, "symtab": DT_SYMTAB,
       "filename": 0x61000041, "module": 0x61000043, "needed_module": 0x61000045,
       "export_lib": 0x61000047, "import_lib": 0x61000049}

# Sony's base64 alphabet; module and library ids in a symbol's "#lib#mod" suffix use it too.
ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-"

STT = {0: "notype", 1: "object", 2: "function", 6: "tls"}


def decode_id(s):
    v = 0
    for c in s:
        v = v * 64 + ALPHABET.index(c)
    return v


class SceElf:
    """module: {name, major, minor}; needed_modules/export_libs/import_libs: {id: {...}};
    symbols: [{nid, lib, mod, bind, type, defined}], lib and mod being names.
    format: "ps4" or "ps5", chosen by the image itself: the PS5's firmware holds one PS4 module.
    tags: [(tag, value)]; string(offset) reads the string table; offset(value) is a table tag's place in the
    file."""

    def __init__(self, path):
        d = open(path, "rb").read()
        if d[:4] != b"\x7fELF":
            raise ValueError(f"{path}: not an ELF (a SELF must be decrypted first)")
        phoff, = struct.unpack_from("<Q", d, 0x20)
        phentsize, phnum = struct.unpack_from("<HH", d, 0x36)
        phs = [struct.unpack_from("<IIQQQQQQ", d, phoff + i * phentsize) for i in range(phnum)]
        dyn = [p for p in phs if p[0] == PT_DYNAMIC]
        lib = [p for p in phs if p[0] == PT_SCE_DYNLIBDATA]
        if not dyn:
            raise ValueError(f"{path}: no PT_DYNAMIC")
        self.format, tag = ("ps4", PS4) if lib else ("ps5", PS5)

        def offset(value):
            """The file offset of a table, from its tag's value."""
            if lib:
                return lib[0][2] + value
            for p in phs:
                if p[0] == PT_LOAD and p[3] <= value < p[3] + p[5]:
                    return p[2] + value - p[3]
            raise ValueError(f"{path}: address {value:#x} is in no PT_LOAD")
        # The SDK version a module or program was built with: a u32 in its parameters, at offset 16
        # on the PS4 and 20 on the PS5, where 16 holds something else.
        param = [p for p in phs if p[0] in (PT_SCE_PROCPARAM, PT_SCE_MODULEPARAM) and p[5] >= 24]
        at = 20 if self.format == "ps5" else 16
        self.sdk_version = struct.unpack_from("<I", d, param[0][2] + at)[0] if param else None
        dynoff, dynsz = dyn[0][2], dyn[0][5]
        tags = []
        for i in range(dynsz // 16):
            t, v = struct.unpack_from("<qQ", d, dynoff + i * 16)
            if t == 0:
                break
            tags.append((t & 0xFFFFFFFFFFFFFFFF, v))
        tv = {}
        for t, v in tags:
            tv.setdefault(t, v)
        stroff, strsz = offset(tv[tag["strtab"]]), tv[tag["strsz"]]
        strtab = d[stroff:stroff + strsz]

        def string(off):
            return strtab[off:strtab.index(b"\0", off)].decode()

        self.tags, self.string, self.offset = tags, string, offset
        self.needed = [string(v) for t, v in tags if t == DT_NEEDED]
        self.soname = next((string(v) for t, v in tags if t == DT_SONAME), None)
        self.filename = next((string(v) for t, v in tags if t == tag["filename"]), None)
        self.module = None
        self.needed_modules, self.export_libs, self.import_libs = {}, {}, {}
        for t, v in tags:
            name = v & 0xFFFFFFFF
            if t in (tag["module"], tag["needed_module"]):
                m = {"name": string(name), "minor": (v >> 32) & 0xFF, "major": (v >> 40) & 0xFF,
                     "id": v >> 48}
                if t == tag["module"]:
                    self.module = m
                else:
                    self.needed_modules[m["id"]] = m
            elif t in (tag["export_lib"], tag["import_lib"]):
                lb = {"name": string(name), "version": (v >> 32) & 0xFFFF, "id": v >> 48}
                (self.export_libs if t == tag["export_lib"] else self.import_libs)[lb["id"]] = lb
        self.symbols = []
        symoff, symsz = offset(tv[tag["symtab"]]), tv[DT_SCE_SYMTABSZ]
        for i in range(symsz // 24):
            st_name, st_info, st_other, st_shndx, st_value, st_size = struct.unpack_from(
                "<IBBHQQ", d, symoff + i * 24)
            name = string(st_name)
            parts = name.split("#")
            if len(parts) != 3:
                continue
            nid, lid, mid = parts[0], decode_id(parts[1]), decode_id(parts[2])
            defined = st_shndx != 0
            if defined:
                libname = self.export_libs.get(lid, {}).get("name")
                modname = self.module["name"] if self.module and mid == self.module["id"] else None
            else:
                libname = self.import_libs.get(lid, {}).get("name")
                modname = self.needed_modules.get(mid, {}).get("name")
            self.symbols.append({"nid": nid, "lib": libname, "mod": modname, "bind": st_info >> 4,
                                 "type": STT.get(st_info & 0xF, str(st_info & 0xF)),
                                 "size": st_size, "defined": defined})

    def exports(self):
        return [s for s in self.symbols if s["defined"] and s["bind"] != 0]

    def imports(self):
        return [s for s in self.symbols if not s["defined"]]

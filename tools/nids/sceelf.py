# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Read the Sony dynamic section of a PS4 ELF: a decrypted system module (.sprx) or an OELF/SELF
body written by create-fself. Written from the public description of the SCE dynamic tags; see
doc-18."""

import struct

PT_DYNAMIC = 2
PT_SCE_DYNLIBDATA = 0x61000000
PT_SCE_PROCPARAM = 0x61000001
PT_SCE_MODULEPARAM = 0x61000002

DT_NEEDED = 1
DT_SONAME = 14
DT_SCE_FINGERPRINT = 0x61000007
DT_SCE_ORIGINAL_FILENAME = 0x61000009
DT_SCE_MODULE_INFO = 0x6100000D
DT_SCE_NEEDED_MODULE = 0x6100000F
DT_SCE_MODULE_ATTR = 0x61000011
DT_SCE_EXPORT_LIB = 0x61000013
DT_SCE_IMPORT_LIB = 0x61000015
DT_SCE_EXPORT_LIB_ATTR = 0x61000017
DT_SCE_IMPORT_LIB_ATTR = 0x61000019
DT_SCE_STRTAB = 0x61000035
DT_SCE_STRSZ = 0x61000037
DT_SCE_SYMTAB = 0x61000039
DT_SCE_SYMTABSZ = 0x6100003F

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
    symbols: [{nid, lib, mod, bind, type, defined}], lib and mod being names."""

    def __init__(self, path):
        d = open(path, "rb").read()
        if d[:4] != b"\x7fELF":
            raise ValueError(f"{path}: not an ELF (a SELF must be decrypted first)")
        phoff, = struct.unpack_from("<Q", d, 0x20)
        phentsize, phnum = struct.unpack_from("<HH", d, 0x36)
        phs = [struct.unpack_from("<IIQQQQQQ", d, phoff + i * phentsize) for i in range(phnum)]
        dyn = [p for p in phs if p[0] == PT_DYNAMIC]
        lib = [p for p in phs if p[0] == PT_SCE_DYNLIBDATA]
        if not dyn or not lib:
            raise ValueError(f"{path}: no PT_DYNAMIC or PT_SCE_DYNLIBDATA")
        # The SDK version a module or program was built with: a u32 at offset 16 of its parameters.
        param = [p for p in phs if p[0] in (PT_SCE_PROCPARAM, PT_SCE_MODULEPARAM) and p[5] >= 20]
        self.sdk_version = struct.unpack_from("<I", d, param[0][2] + 16)[0] if param else None
        dynoff, dynsz = dyn[0][2], dyn[0][5]
        base = lib[0][2]
        tags = []
        for i in range(dynsz // 16):
            t, v = struct.unpack_from("<qQ", d, dynoff + i * 16)
            if t == 0:
                break
            tags.append((t & 0xFFFFFFFFFFFFFFFF, v))
        tv = {}
        for t, v in tags:
            tv.setdefault(t, v)
        stroff, strsz = base + tv[DT_SCE_STRTAB], tv[DT_SCE_STRSZ]
        strtab = d[stroff:stroff + strsz]

        def string(off):
            return strtab[off:strtab.index(b"\0", off)].decode()

        self.needed = [string(v) for t, v in tags if t == DT_NEEDED]
        self.soname = next((string(v) for t, v in tags if t == DT_SONAME), None)
        self.filename = next((string(v) for t, v in tags if t == DT_SCE_ORIGINAL_FILENAME), None)
        self.module = None
        self.needed_modules, self.export_libs, self.import_libs = {}, {}, {}
        for t, v in tags:
            name = v & 0xFFFFFFFF
            if t in (DT_SCE_MODULE_INFO, DT_SCE_NEEDED_MODULE):
                m = {"name": string(name), "minor": (v >> 32) & 0xFF, "major": (v >> 40) & 0xFF,
                     "id": v >> 48}
                if t == DT_SCE_MODULE_INFO:
                    self.module = m
                else:
                    self.needed_modules[m["id"]] = m
            elif t in (DT_SCE_EXPORT_LIB, DT_SCE_IMPORT_LIB):
                lb = {"name": string(name), "version": (v >> 32) & 0xFFFF, "id": v >> 48}
                (self.export_libs if t == DT_SCE_EXPORT_LIB else self.import_libs)[lb["id"]] = lb
        self.symbols = []
        symoff, symsz = base + tv[DT_SCE_SYMTAB], tv[DT_SCE_SYMTABSZ]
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

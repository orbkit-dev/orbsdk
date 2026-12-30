#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""orbsdk's NID database (nids/) and the import stubs made from it. ORB-12; see
doc-18.

Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage

  orbis-nids.py nid <name>...                       print each name's NID
  orbis-nids.py verify <ps4libdoc .json|dir>...     check the NID algorithm against name/NID pairs
  orbis-nids.py bootstrap --console <dir, holding system/common/lib/*.sprx as on the console> --ps4libdoc <dir> [--ps4libdoc-json <dir>]
                          [--orbabi <its include/orbis or include/prospero>]
                          [--clang <orbis-clang> --include <sysroot/usr/include>]
                          [--firmware <text>] [--source <text>] --out <nids/>
  orbis-nids.py stubs --db <nids/> --out <dir> --llvm-bin <dir> [--library <name>]... [--exclude <name>]...
  orbis-nids.py imports <oelf|elf>...               a SELF body's import tables, one line per symbol
  orbis-nids.py check --db <nids/> <oelf>...        every import names a library of the right module
                                                    and a NID that library exports
  orbis-nids.py compare <a.oelf> <b.oelf>           modules, libraries and NIDs of two programs
"""

import argparse
import collections
import glob
import json
import os
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "nids"))
import arity  # noqa: E402
import db  # noqa: E402
from nid import nid, nid_value  # noqa: E402
from sceelf import SceElf  # noqa: E402


def die(msg):
    print(f"FAILED  {msg}", file=sys.stderr)
    sys.exit(1)


# --- nid / verify ------------------------------------------------------------------------------

def cmd_nid(a):
    for n in a.names:
        print(f"{nid(n)}  {nid_value(n):016X}  {n}")


def _ps4libdoc_files(paths):
    for p in paths:
        if os.path.isdir(p):
            yield from sorted(glob.glob(os.path.join(p, "**", "*.json"), recursive=True))
        else:
            yield p


def _ps4libdoc_symbols(paths):
    for f in _ps4libdoc_files(paths):
        d = json.load(open(f, encoding="utf-8-sig"))
        for m in d.get("modules", []):
            for lib in m.get("libraries", []):
                for s in lib.get("symbols", []):
                    yield f, s


def cmd_verify(a):
    ok = bad = 0
    for f, s in _ps4libdoc_symbols(a.paths):
        if not s.get("name"):
            continue
        if nid_value(s["name"]) == s["id"] and nid(s["name"]) == s["encoded_id"]:
            ok += 1
        else:
            bad += 1
            print(f"MISMATCH {f}: {s['name']} {s['encoded_id']} computed {nid(s['name'])}")
    print(f"{ok} names agree, {bad} disagree")
    return 1 if bad or not ok else 0


# --- bootstrap -----------------------------------------------------------------------------------

def orbabi_names(include):
    """(module, nid, name) for every name in orbabi's <module>.names.h."""
    files = sorted(glob.glob(os.path.join(include, "*.names.h")))
    if not files:
        die(f"no *.names.h in {include}")
    for p in files:
        with open(p, encoding="utf-8") as f:
            for n, k in re.findall(r'^#define (?:ORBIS|PROSPERO)_NID_(\S+)\s+"([^"]{11})"', f.read(), re.M):
                yield os.path.basename(p)[:-len(".names.h")], k, n


def _names(a):
    """{nid: name} from orbabi's name lists, if given, and then ps4libdoc's known_names.txt and the names
    in a firmware branch. orbabi comes first, so its name stands where the two differ. decision-34"""
    names, collisions = {}, []

    def add(n):
        k = nid(n)
        if k in names and names[k] != n:
            collisions.append((k, names[k], n))
        else:
            names[k] = n
    if a.orbabi:
        for _, k, n in orbabi_names(a.orbabi):
            if nid(n) != k:
                die(f"orbabi names {k} {n}, which hashes to {nid(n)}")
            add(n)
    with open(os.path.join(a.ps4libdoc, "known_names.txt"), encoding="utf-8-sig") as f:
        for line in f:
            if line.strip():
                add(line.rstrip("\r\n"))
    if a.ps4libdoc_json:
        for _, s in _ps4libdoc_symbols([a.ps4libdoc_json]):
            if s.get("name"):
                add(s["name"])
    return names, collisions


def _modules(console):
    """{module name: [(file, SceElf)], preferred file first} for the modules in system/common/lib, and
    system_ex/common_ex/lib on a PS5, the ones a program may load; system/priv/lib is the system's own."""
    by = collections.defaultdict(list)
    for f in sorted(glob.glob(os.path.join(console, "system", "common", "lib", "*.sprx"))
                    + glob.glob(os.path.join(console, "system_ex", "common_ex", "lib", "*.sprx"))):
        try:
            e = SceElf(f)
        except (ValueError, KeyError, IndexError) as x:
            print(f"skip     {f}: {x}", file=sys.stderr)
            continue
        if e.module:
            by[e.module["name"]].append((f, e))
    # A PS5 has two files for some modules: <name>.native.sprx, and <name>.sprx for PS4 programs, which
    # has the PS4's exports and libSceGnmDriver under it. A PS5 program gets the first. doc-30.
    files = {f for lst in by.values() for f, _ in lst}
    by = {m: [(f, e) for f, e in lst if f[:-len(".sprx")] + ".native.sprx" not in files] for m, lst in by.items()}
    by = {m: lst for m, lst in by.items() if lst}
    for m, lst in by.items():
        # The file named after the module first: libkernel.sprx, not libkernel_sys.sprx.
        lst.sort(key=lambda fe: (os.path.basename(fe[0]) not in (m + ".sprx", m + ".native.sprx"), fe[0]))
    return by


def cmd_bootstrap(a):
    names, collisions = _names(a)
    print(f"names    {len(names)} distinct NIDs named; {len(collisions)} name collisions")
    for c in collisions:
        print(f"collision {c}")
    declared = []
    if a.clang:
        # Sony's functions come from orbabi alone; the sysroot's copy, orbis/ or prospero/, is not read.
        platforms = ("orbis", "prospero")
        orbabi, platform = os.path.split(os.path.normpath(a.orbabi))
        for label, root, only, skip in (("orbabi", orbabi, platform, ()), ("sysroot", a.include, None, ("c++",) + platforms)):
            with tempfile.TemporaryDirectory() as t:
                ar, failed, n = arity.from_headers(a.clang, root, t, label, only, skip)
            print(f"arity    {n} headers of {label} parsed as C, {len(failed)} did not compile alone, "
                  f"{len(ar)} functions declared")
            declared.append(ar)
    mods = _modules(a.console)
    if not mods:
        die(f"no modules in {a.console}/system/common/lib")
    if a.firmware is None:
        # The SDK version libkernel was built with: 0x11008001 is 11.00.
        v = mods["libkernel"][0][1].sdk_version if "libkernel" in mods else None
        a.firmware = f"{v >> 24:x}.{(v >> 16) & 0xFF:02x}" if v else "unknown"
    print(f"console  {len(mods)} modules, firmware {a.firmware}")
    os.makedirs(a.out, exist_ok=True)
    for p in glob.glob(os.path.join(a.out, "*.yaml")):
        os.remove(p)
    tot = collections.Counter()
    rel = lambda p: "/" + os.path.relpath(p, a.console).replace(os.sep, "/")  # noqa: E731
    for m, files in sorted(mods.items()):
        # Several files can carry one module name. A library the file named after the module
        # exports is taken from that file alone (libkernel from libkernel.sprx, not libkernel_sys);
        # any other library from every file that exports it (libSceJson2 from libSceJson2.sprx;
        # libSceFreeType from the five libSceFreeType*.sprx, none of which is libSceFreeType.sprx).
        canonical = files[0][1] if os.path.basename(files[0][0]) in (m + ".sprx", m + ".native.sprx") else None
        own = {s["lib"] for s in canonical.exports()} if canonical else set()
        libs, lib_file, lib_ver, seen = collections.defaultdict(list), collections.defaultdict(list), {}, set()
        exported = collections.Counter()
        for f, e in files:
            for s in e.exports():
                if s["lib"] in own and e is not canonical:
                    continue
                if f not in lib_file[s["lib"]]:
                    lib_file[s["lib"]].append(f)
                if (s["lib"], s["nid"]) in seen:
                    continue
                seen.add((s["lib"], s["nid"]))
                lib_ver[s["lib"]] = next((lb["version"] for lb in e.export_libs.values() if lb["name"] == s["lib"]), 0)
                exported[s["lib"]] += 1
                n = names.get(s["nid"])
                if n is None:
                    continue
                ent = {"name": n, "nid": s["nid"], "type": s["type"]}
                if s["type"] == "function":
                    ent.update(arity.resolve(n, *declared))
                elif s["type"] in ("object", "tls"):
                    ent["size"] = s["size"]
                libs[s["lib"]].append(ent)
        if not libs:
            continue
        f, e = files[0]
        mod = {"module": m, "file": rel(f), "firmware": a.firmware, "version": [e.module["major"], e.module["minor"]],
               "source": a.source, "libraries": []}
        if e.sdk_version is not None:
            mod["sdk_version"] = f"0x{e.sdk_version:08x}"
        if len(files) > 1:
            mod["variants"] = [rel(v) for v, _ in files[1:]]
        for lname in sorted(libs):
            syms = sorted(libs[lname], key=lambda s: (s["name"], s["nid"]))
            lib = {"library": lname, "version": lib_ver[lname], "exported": exported[lname], "named": len(syms),
                   "symbols": syms}
            if lib_file[lname] != [f]:
                lib["file"] = [rel(x) for x in lib_file[lname]]
            mod["libraries"].append(lib)
            tot["libraries"] += 1
            tot["named"] += len(syms)
            tot["exported"] += exported[lname]
            for s in syms:
                if s["type"] == "function":
                    tot["functions"] += 1
                    k = "args_known" if isinstance(s.get("args"), int) else (
                        "args_conflict" if s.get("args_conflict") else "args_unknown")
                    tot[k] += 1
                    if isinstance(s.get("args"), int):
                        tot["from_" + s["args_from"].split(":")[0]] += 1
        tot["modules"] += 1
        header = [f"orbsdk NID database: module {m}. Generated by tools/orbis-nids.py bootstrap; do not edit.",
                  "Names from ps4libdoc (https://github.com/idc/ps4libdoc), intersected with the exports of",
                  f"{', '.join(rel(v) for v, _ in files)}",
                  f"read from a console on firmware {a.firmware}. Licence: nids/LICENSE; see nids/NOTICE.md."]
        if a.orbabi:
            header[1] = "Names from orbabi and ps4libdoc (credits: nids/NOTICE.md), intersected with the exports of"
        if e.format == "ps5":
            header[3] = f"read from a PlayStation 5 on firmware {a.firmware}. Licence: nids/LICENSE; see nids/NOTICE.md."
        db.write(os.path.join(a.out, m + ".yaml"), mod, header)
    print("database " + ", ".join(f"{k} {v}" for k, v in sorted(tot.items())))
    return 0


# --- stubs ---------------------------------------------------------------------------------------

def _asm_name(n):
    return '"' + n.replace("\\", "\\\\").replace('"', '\\"') + '"'


def stub_asm(lib):
    """Assembly for one library's import stub: each function is `movabs $<NID>, %rax; ret`, 11 bytes
    that are never run; objects and TLS objects are zero-filled at their exported size."""
    out = [".text"]
    data, tls = [], []
    for s in lib["symbols"]:
        q = _asm_name(s["name"])
        if s["type"] == "object":
            data.append(s)
        elif s["type"] == "tls":
            tls.append(s)
        else:
            out += [f".globl {q}", f".type {q},@function", f"{q}:",
                    f"  movabsq $0x{nid_value(s['name']):016x}, %rax", "  ret", f".size {q}, 11"]
    if data:
        out.append(".data")
        for s in data:
            q = _asm_name(s["name"])
            size = s.get("size") or 8
            out += [".p2align 3", f".globl {q}", f".type {q},@object", f".size {q}, {size}", f"{q}:", f"  .zero {size}"]
    if tls:
        out.append('.section .tbss,"awT",@nobits')
        for s in tls:
            q = _asm_name(s["name"])
            size = s.get("size") or 8
            out += [".p2align 3", f".globl {q}", f".type {q},@tls_object", f".size {q}, {size}", f"{q}:", f"  .zero {size}"]
    return "\n".join(out) + "\n"


def cmd_stubs(a):
    mods = db.read_all(a.db)
    if not mods:
        die(f"no database in {a.db}")
    libs = {}
    for m, mod in mods.items():
        for lib in mod["libraries"]:
            ln = lib["library"]
            if ln in libs:
                die(f"library {ln} is exported by two modules: {libs[ln][0]} and {m}")
            libs[ln] = (m, lib)
    want = [ln for ln in (a.library or sorted(libs)) if ln not in a.exclude]
    missing = [w for w in want if w not in libs]
    if missing:
        die(f"not in the database: {' '.join(missing)}")
    os.makedirs(a.out, exist_ok=True)
    clang = os.path.join(a.llvm_bin, "clang")
    lld = os.path.join(a.llvm_bin, "ld.lld")
    with tempfile.TemporaryDirectory() as t:
        for ln in want:
            m, lib = libs[ln]
            s = os.path.join(t, ln + ".s")
            o = os.path.join(t, ln + ".o")
            with open(s, "w") as f:
                f.write(stub_asm(lib))
            # The SONAME is what a program's DT_NEEDED records and what orbis-elf reads the
            # library name from; for the libraries of a module that bear its name it is the module.
            so = os.path.join(a.out, ln + ".so")
            r = subprocess.run([clang, "--target=x86_64-unknown-freebsd11", "-c", s, "-o", o], capture_output=True, text=True)
            if r.returncode:
                die(f"{ln}: assembly failed:\n{r.stderr}")
            r = subprocess.run([lld, "-shared", "-m", "elf_x86_64", "--hash-style=sysv", "-soname", ln + ".so",
                                "-z", "noexecstack", o, "-o", so], capture_output=True, text=True)
            if r.returncode:
                die(f"{ln}: link failed:\n{r.stderr}")
    print(f"stubs    {len(want)} import libraries in {a.out}")
    return 0


# --- imports / check / compare --------------------------------------------------------------------

def _names_by_nid(dbdir):
    out = {}
    if dbdir and os.path.isdir(dbdir):
        for mod in db.read_all(dbdir).values():
            for lib in mod["libraries"]:
                for s in lib["symbols"]:
                    out[s["nid"]] = s["name"]
    return out


def cmd_imports(a):
    names = _names_by_nid(a.db)
    for f in a.files:
        e = SceElf(f)
        print(f"# {f}")
        print(f"#   DT_NEEDED           {' '.join(e.needed)}")
        print(f"#   SCE_NEEDED_MODULE   {' '.join(sorted(m['name'] for m in e.needed_modules.values()))}")
        print(f"#   SCE_IMPORT_LIB      {' '.join(sorted(lb['name'] for lb in e.import_libs.values()))}")
        for s in sorted(e.imports(), key=lambda s: (s["mod"] or "", s["lib"] or "", s["nid"])):
            print(f"{s['mod']}\t{s['lib']}\t{s['nid']}\t{s['type']}\t{names.get(s['nid'], '?')}")
    return 0


def cmd_check(a):
    mods = db.read_all(a.db)
    lib_mod, exported = {}, collections.defaultdict(set)
    for m, mod in mods.items():
        for lib in mod["libraries"]:
            lib_mod[lib["library"]] = m
            exported[lib["library"]] |= {s["nid"] for s in lib["symbols"]}
    rc = 0
    for f in a.files:
        e = SceElf(f)
        bad = []
        mods_needed = {m["name"] for m in e.needed_modules.values()}
        for lb in e.import_libs.values():
            want = lib_mod.get(lb["name"])
            if want is None:
                bad.append(f"library {lb['name']} is in no module of the database")
            elif want not in mods_needed:
                bad.append(f"library {lb['name']} belongs to module {want}, which is not a needed module")
        for s in e.imports():
            if lib_mod.get(s["lib"]) != s["mod"]:
                bad.append(f"{s['nid']} is imported from {s['lib']} in {s['mod']}; the database puts {s['lib']} in {lib_mod.get(s['lib'])}")
            elif s["nid"] not in exported[s["lib"]]:
                bad.append(f"{s['nid']} is not exported by {s['lib']} on the database's firmware")
        needed = sorted(e.needed)
        want_needed = sorted(db.needed_file(m, mods.get(m, {})) if e.format == "ps5" else m + ".prx" for m in mods_needed)
        if needed != want_needed:
            bad.append(f"DT_NEEDED {needed} is not the needed modules {want_needed}")
        print(f"{'ok  ' if not bad else 'BAD '}     {f}: {len(e.imports())} imports from "
              f"{len(e.import_libs)} libraries in {len(mods_needed)} modules ({' '.join(sorted(mods_needed))})")
        for b in bad:
            print(f"         {b}")
        rc |= bool(bad)
    return rc


def _table(f):
    e = SceElf(f)
    return (sorted(e.needed), sorted(m["name"] for m in e.needed_modules.values()),
            {(s["mod"], s["lib"], s["nid"], s["type"]) for s in e.imports()})


def cmd_compare(a):
    names = _names_by_nid(a.db)
    na, ma, sa = _table(a.a)
    nb, mb, sb = _table(a.b)
    same = na == nb and ma == mb and sa == sb
    print(f"{'same' if same else 'DIFFERENT'}  {a.a}  {a.b}")
    print(f"  DT_NEEDED          {' '.join(na)}" + ("" if na == nb else f"  |  {' '.join(nb)}"))
    print(f"  SCE_NEEDED_MODULE  {' '.join(ma)}" + ("" if ma == mb else f"  |  {' '.join(mb)}"))
    print(f"  imports            {len(sa)} | {len(sb)}; common {len(sa & sb)}")
    for s in sorted(sa - sb):
        print(f"  only first:  {s[0]} {s[1]} {s[2]} {s[3]} {names.get(s[2], '?')}")
    for s in sorted(sb - sa):
        print(f"  only second: {s[0]} {s[1]} {s[2]} {s[3]} {names.get(s[2], '?')}")
    return 0 if same else 1


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("nid"); s.add_argument("names", nargs="+"); s.set_defaults(fn=cmd_nid)
    s = sub.add_parser("verify"); s.add_argument("paths", nargs="+"); s.set_defaults(fn=cmd_verify)
    s = sub.add_parser("bootstrap")
    s.add_argument("--console", required=True); s.add_argument("--ps4libdoc", required=True)
    s.add_argument("--ps4libdoc-json"); s.add_argument("--orbabi"); s.add_argument("--clang"); s.add_argument("--include")
    s.add_argument("--firmware")
    s.add_argument("--source", default=""); s.add_argument("--out", required=True); s.set_defaults(fn=cmd_bootstrap)
    s = sub.add_parser("stubs"); s.add_argument("--db", required=True); s.add_argument("--out", required=True)
    s.add_argument("--llvm-bin", required=True); s.add_argument("--library", action="append", default=[])
    s.add_argument("--exclude", action="append", default=[])
    s.set_defaults(fn=cmd_stubs)
    s = sub.add_parser("imports"); s.add_argument("--db"); s.add_argument("files", nargs="+"); s.set_defaults(fn=cmd_imports)
    s = sub.add_parser("check"); s.add_argument("--db", required=True); s.add_argument("files", nargs="+"); s.set_defaults(fn=cmd_check)
    s = sub.add_parser("compare"); s.add_argument("--db"); s.add_argument("a"); s.add_argument("b"); s.set_defaults(fn=cmd_compare)
    a = p.parse_args()
    if a.cmd == "bootstrap" and a.clang and not (a.include and a.orbabi):
        p.error("--clang needs --include and --orbabi")
    if a.cmd == "bootstrap" and a.include and not a.clang:
        p.error("--include needs --clang")
    sys.exit(a.fn(a) or 0)


if __name__ == "__main__":
    main()

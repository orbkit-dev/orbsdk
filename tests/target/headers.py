#!/usr/bin/env python3
# Copyright (c) 2027 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
"""Each header is in the sysroot unchanged, and a library of the sysroot defines every function that it declares.

    tests/target/headers.py <sysroot> <clang++> <llvm-nm> <header>...
"""
import filecmp, glob, json, os, subprocess, sys

# Its functions are in share/orbsdk/runtime/ps4-app, which a program compiles itself.
NOT_IN_A_LIBRARY = {"ps4_app.h"}


def declared(clang, header):
    ast = json.loads(subprocess.run([clang, "-x", "c++", "-fsyntax-only", "-Xclang", "-ast-dump=json", header],
                                    check=True, capture_output=True, text=True).stdout)

    def walk(node):
        for c in node.get("inner", []):
            loc = c.get("loc", {})
            loc = loc.get("expansionLoc", loc)
            if c["kind"] in ("LinkageSpecDecl", "NamespaceDecl"):
                yield from walk(c)
            elif c["kind"] == "FunctionDecl" and loc and "includedFrom" not in loc and not c.get("isImplicit"):
                if not any(i["kind"] == "CompoundStmt" for i in c.get("inner", [])):
                    yield c.get("mangledName", c["name"])

    return set(walk(ast))


def main(sysroot, clang, nm, *headers):
    defined = set()
    for a in glob.glob(f"{sysroot}/usr/lib/*.a"):
        out = subprocess.run([nm, "--defined-only", "-g", a], check=True, capture_output=True, text=True).stdout
        defined.update(l.split()[-1] for l in out.splitlines() if len(l.split()) >= 3)
    wrong = total = 0
    for h in headers:
        name = os.path.basename(h)
        installed = f"{sysroot}/usr/include/{name}"
        if not os.path.isfile(installed) or not filecmp.cmp(h, installed, shallow=False):
            print(f"{name} is not in {sysroot}, or is another version", file=sys.stderr)
            wrong += 1
            continue
        functions = declared(clang, installed)
        total += len(functions)
        missing = sorted(functions - defined) if name not in NOT_IN_A_LIBRARY else []
        if missing:
            print(f"{name} declares what no library of {sysroot} defines: {' '.join(missing)}", file=sys.stderr)
            wrong += 1
    if not total:
        print("no header declares a function, so this proved nothing", file=sys.stderr)
    return 1 if wrong or not total else 0


sys.exit(main(*sys.argv[1:]))

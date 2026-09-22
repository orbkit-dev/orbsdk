# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Argument counts for the NID database, from C prototypes.

Two sources: the assembled sysroot's headers, parsed as C by clang (-ast-dump=json), and
declarations of sce* functions in the consumers' sources. An unprototyped `f()` in C says nothing
about arity and is never counted as 0; only `f(void)` is. See doc-18."""

import json
import os
import re
import subprocess
import sys


def _fn_type(qual):
    """(fixed parameter count, variadic) from a clang function qualType, or None if unprototyped."""
    i = qual.find("(")
    if i < 0:
        return None
    # the outermost parameter list: the last top-level (...) group
    depth, start, end = 0, None, None
    for j, c in enumerate(qual):
        if c == "(":
            if depth == 0:
                start = j
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                end = j
    inner = qual[start + 1:end].strip()
    if inner == "":
        return None
    if inner == "void":
        return 0, False
    parts = _split_params(inner)
    variadic = parts[-1].strip() == "..."
    if variadic:
        parts = parts[:-1]
    return len(parts), variadic


def _split_params(s):
    parts, depth, cur = [], 0, ""
    for c in s:
        if c in "([{<":
            depth += 1
        elif c in ")]}>":
            depth -= 1
        if c == "," and depth == 0:
            parts.append(cur)
            cur = ""
        else:
            cur += c
    parts.append(cur)
    return [p for p in parts if p.strip()]


def _walk(node, state, out, root):
    """Visit the AST in document order; clang prints a location's file only when it changes."""
    if isinstance(node, dict):
        if "line" in node and "file" in node:
            state["file"] = node["file"]
        if node.get("kind") == "FunctionDecl" and "name" in node and not node.get("isInvalid"):
            loc = node.get("loc", {})
            for k in ("expansionLoc", "spellingLoc"):
                if k in loc and "file" in loc[k]:
                    state["file"] = loc[k]["file"]
                    break
            else:
                if "file" in loc:
                    state["file"] = loc["file"]
            f = os.path.normpath(state.get("file", ""))
            if f.startswith(root):
                out.append((node["name"], node.get("type", {}).get("qualType", ""), os.path.relpath(f, root)))
        for k, v in node.items():
            if k in ("loc", "range") or isinstance(v, (dict, list)):
                _walk(v, state, out, root)
    elif isinstance(node, list):
        for v in node:
            _walk(v, state, out, root)


PRELUDE = "#include <stddef.h>\n#include <stdint.h>\n#include <stdbool.h>\n#include <sys/types.h>\n"


def from_sysroot(clang, include_root, workdir):
    """{name: [(count|None, variadic, qualType, header)]} from every header under include_root,
    each parsed alone as C; and the headers that did not parse cleanly."""
    include_root = os.path.normpath(os.path.realpath(include_root))
    headers = []
    for d, _, fs in os.walk(include_root):
        rel = os.path.relpath(d, include_root)
        if rel.split(os.sep)[0] in ("c++",):
            continue
        headers += [os.path.relpath(os.path.join(d, f), include_root) for f in fs if f.endswith(".h")]
    found, failed = {}, []
    tu = os.path.join(workdir, "arity-tu.c")
    for h in sorted(headers):
        # Alone first; then after the types many SDK headers use without including (size_t, bool);
        # then, still failing, whatever declarations clang did parse, less the invalid ones.
        for prelude in ("", PRELUDE):
            with open(tu, "w") as f:
                f.write(f"{prelude}#include <{h}>\n")
            p = subprocess.run([clang, "-x", "c", "-fsyntax-only", "-ferror-limit=0", "-Xclang", "-ast-dump=json", tu],
                               capture_output=True)
            if p.returncode == 0:
                break
        if p.returncode != 0:
            failed.append(h)
        try:
            ast = json.loads(p.stdout)
        except ValueError:
            continue
        out = []
        _walk(ast, {}, out, include_root)
        for name, qual, hdr in out:
            ft = _fn_type(qual)
            e = (ft[0] if ft else None, ft[1] if ft else False, qual, hdr)
            lst = found.setdefault(name, [])
            if e not in lst:
                lst.append(e)
    return found, failed, len(headers)


DECL = re.compile(
    r"^\s*(?:extern\s+(?:\"C\"\s+)?)?(?:static\s+|inline\s+|__attribute__\(\([^)]*\)\)\s*)*"
    r"(?:const\s+|unsigned\s+|signed\s+|struct\s+)?[A-Za-z_][\w:]*[\s\*&]+(?:\w+\s+)*\**\s*"
    r"(sce[A-Z]\w*)\s*\(([^;{}]*)\)\s*(?:__attribute__\(\(.*\)\)\s*)?;")
SRC_EXT = (".c", ".h", ".cpp", ".cc", ".cxx", ".hpp", ".hh", ".inl", ".m")
PS4_PATH = re.compile(r"ps4|orbis", re.I)
CXX_EXT = (".cpp", ".cc", ".cxx", ".hpp", ".hh")


def from_consumers(roots):
    """{name: [(count|None, variadic, decl, 'repo/path:line')]} from one-line declarations."""
    found = {}
    for root in roots:
        if not os.path.isdir(root):
            continue
        p = subprocess.run(["git", "-C", root, "grep", "-n", "-I", "-E", r"sce[A-Z][A-Za-z0-9_]*\s*\(", "--"]
                           + [f"*{e}" for e in SRC_EXT], capture_output=True, text=True, errors="replace")
        for line in p.stdout.splitlines():
            path, ln, text = line.split(":", 2)
            # Only PS4 code: RetroArch also carries PSP and Vita code with sce* functions of the
            # same names and other signatures.
            if not PS4_PATH.search(path):
                continue
            m = DECL.match(text)
            if not m or re.match(r"\s*(return|if|while|else|case)\b", text):
                continue
            name, params = m.group(1), m.group(2).strip()
            if params == "":
                ft = (0, False) if path.endswith(CXX_EXT) else None
            elif params == "void":
                ft = (0, False)
            else:
                parts = _split_params(params)
                variadic = parts[-1].strip() == "..."
                ft = (len(parts) - variadic, variadic)
            src = f"{os.path.basename(os.path.normpath(root))}/{path}:{ln}"
            found.setdefault(name, []).append((ft[0] if ft else None, ft[1] if ft else False, text.strip(), src))
    return found


def resolve(name, sysroot, consumers):
    """The database's args fields for one function: a count, or unknown, or both counts if two
    prototyped sources disagree."""
    sys_p = [e for e in sysroot.get(name, []) if e[0] is not None]
    con_p = [e for e in consumers.get(name, []) if e[0] is not None]
    cands = [(e[0], e[1], "sysroot:" + e[3], e[2]) for e in sys_p] + [(e[0], e[1], e[3], e[2]) for e in con_p]
    if not cands:
        return {"args": "unknown"}
    counts = {}
    for n, var, src, sig in cands:
        counts.setdefault((n, var), []).append((src, sig))
    if len(counts) == 1:
        (n, var), srcs = next(iter(counts.items()))
        r = {"args": n, "args_from": srcs[0][0], "sig": srcs[0][1]}
        if var:
            r["variadic"] = True
        return r
    keys = sorted(counts)
    return {"args": [k[0] for k in keys], "args_from": [counts[k][0][0] for k in keys], "args_conflict": True}


if __name__ == "__main__":
    print(_fn_type(sys.argv[1]))

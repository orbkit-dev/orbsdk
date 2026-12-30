# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Argument counts for the NID database, from C prototypes.

Two sources, both parsed as C by clang (-ast-dump=json): the pinned orbabi's headers for Sony's functions,
and the assembled sysroot's for the C library's. An unprototyped `f()` in C says nothing about arity and is
never counted as 0; only `f(void)` is. See doc-18 and decision-32."""

import json
import os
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


def from_headers(clang, include_root, workdir, label, only=None, skip=()):
    """{name: [(count|None, variadic, qualType, "label:header")]} from every header under include_root, each
    parsed alone as C, and the headers that did not parse cleanly. only and skip are top directories: what a
    header of another directory declares is left out, also when a header that is read includes it."""
    def wanted(rel):
        top = rel.split(os.sep)[0]
        return top not in skip and (only is None or top == only)
    include_root = os.path.normpath(os.path.realpath(include_root))
    headers = []
    for d, _, fs in os.walk(include_root):
        rel = [os.path.relpath(os.path.join(d, f), include_root) for f in fs if f.endswith(".h")]
        headers += [h for h in rel if wanted(h)]
    found, failed = {}, []
    tu = os.path.join(workdir, "arity-tu.c")
    for h in sorted(headers):
        # Alone first; then after the types many SDK headers use without including (size_t, bool);
        # then, still failing, whatever declarations clang did parse, less the invalid ones.
        for prelude in ("", PRELUDE):
            with open(tu, "w") as f:
                f.write(f"{prelude}#include <{h}>\n")
            p = subprocess.run([clang, "-x", "c", "-I", include_root, "-fsyntax-only", "-ferror-limit=0", "-Xclang", "-ast-dump=json", tu],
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
            if not wanted(hdr):
                continue
            ft = _fn_type(qual)
            e = (ft[0] if ft else None, ft[1] if ft else False, qual, f"{label}:{hdr}")
            lst = found.setdefault(name, [])
            if e not in lst:
                lst.append(e)
    return found, failed, len(headers)


def resolve(name, *sources):
    """The database's args fields for one function: a count, or unknown, or both counts if two
    prototyped sources disagree."""
    cands = [(e[0], e[1], e[3], e[2]) for src in sources for e in src.get(name, []) if e[0] is not None]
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

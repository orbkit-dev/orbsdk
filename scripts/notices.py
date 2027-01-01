#!/usr/bin/env python3
# Copyright (c) 2027 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
"""Collect the copyright notices of the sources that a build compiled.

    scripts/notices.py <ninja build directory> <name>=<source directory>... > NOTICES

Each object's sources and headers are read from ninja's own record, and those outside the source directories are left
out. A notice that several files have is printed once. See doc-53.
"""
import os, re, subprocess, sys

BLOCK = re.compile(rb"/\*.*?\*/|(?:^[ \t]*(?://|#|;|dnl)[^\n]*\n(?:[ \t]*\n)*)+", re.S | re.M)
# A notice, and not code that has the word in it: a year, a name after (c), or "Copyright" that begins a line.
NOTICE = re.compile(r"copyright\s+(?:\(c\)|©|\d{4}|by\b|holders?:|[A-Z])|\(c\)\s*(?:copyright|\d{4})|SPDX-FileCopyrightText", re.I)


def clean(raw):
    lines = []
    for line in raw.decode("utf-8", "replace").splitlines():
        line = re.sub(r"^\s*(?:/\*+[-!]?|\*+/|\*+(?!/)|//+|#+|;+|dnl\b)?", "", line)
        lines.append(re.sub(r"\s*\*+/\s*$", "", line).rstrip())
    indent = min((len(l) - len(l.lstrip()) for l in lines if l.strip()), default=0)
    lines = [l[indent:] if l[:indent].isspace() or not indent else l.lstrip() for l in lines]
    while lines and not lines[0].strip(" -=*"):
        lines.pop(0)
    while lines and not lines[-1].strip(" -=*"):
        lines.pop()
    return "\n".join(lines)


def sources(build, roots):
    out = subprocess.run(["ninja", "-C", build, "-t", "deps"], check=True, capture_output=True, text=True).stdout
    found = {}
    for line in out.splitlines():
        if not line.startswith("    "):
            continue
        path = os.path.realpath(os.path.join(build, line.strip()))
        for name, root in roots:
            if path.startswith(root + os.sep):
                found[name + "/" + os.path.relpath(path, root)] = path
                break
    return found


def main(args):
    if len(args) < 2 or any("=" not in a for a in args[1:]):
        sys.exit(__doc__)
    roots = [(n, os.path.realpath(p)) for n, p in (a.split("=", 1) for a in args[1:])]
    found = sources(args[0], roots)
    if not found:
        sys.exit(f"FAILED  ninja has no record of a source in {args[0]}")
    notices = {}
    for name, path in sorted(found.items()):
        with open(path, "rb") as f:
            data = f.read()
        for m in BLOCK.finditer(data):
            text = clean(m.group())
            if NOTICE.search(text):
                notices.setdefault(" ".join(text.split()), (text, []))[1].append(name)
    for text, files in sorted(notices.values(), key=lambda v: v[1]):
        more = f" and {len(files) - 3} more" if len(files) > 3 else ""
        print("=" * 100 + "\n" + ", ".join(files[:3]) + more + "\n" + "-" * 100 + "\n" + text + "\n")
    print(f"{len(found)} sources, {len(notices)} notices", file=sys.stderr)


main(sys.argv[1:])

#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Decide, for every name the libc's syscall bottom would define, where it goes on this console.
ORB-56, doc-21.

usage: libc-syscalls.py [--check]

FreeBSD's libc defines three names per syscall from syscalls.master (s, _s, __sys_s), and its
libthr seam calls _pthread_* and __libc_* names. libkernel is that bottom half and that libthr, so
each name is one of:

  libc        the libc defines it itself; nothing to do
  libkernel   libkernel exports it under this very name; the import stub resolves it
  thunk T     libkernel exports it under another spelling T; a jump to T is generated
  enosys      libkernel exports no spelling of it; it sets errno to ENOSYS and returns -1

Writes runtime/libc/sys/syscalls.tab (committed). The exports are nids/libkernel.yaml's, and what
the libc defines is read off build/libc's objects, so run scripts/build-libc.sh first. --check
regenerates the table and fails if it differs. It also fails if the libc leaves any other name
undefined that libkernel does not export.

Exit codes: 0 ok · 1 failed (including "no libc objects", which sys.exit reports as 1) · 2 usage
"""
import argparse
import glob
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TAB = os.path.join(ROOT, "runtime/libc/sys/syscalls.tab")

def env():
    out = subprocess.run(["bash", "-c", f'source "{ROOT}/scripts/env.sh" && '
                          'printf "%s\\n%s\\n%s\\n" "$ORBSDK_FREEBSD" "$ORBSDK_BUILD" "$ORBSDK_LLVM_BIN"'],
                         capture_output=True, text=True, check=True).stdout.split("\n")
    return out[0], out[1], out[2]


def exports():
    names = set()
    for ln in open(os.path.join(ROOT, "nids/libkernel.yaml"), encoding="utf-8"):
        m = re.search(r'"name": "([^"]+)"', ln)
        if m:
            names.add(m.group(1))
    return names


def libc_symbols(build, llvm):
    """(defined, undefined) over the libc's objects, without the generated sysstub_*.S stubs."""
    objs = [o for o in glob.glob(os.path.join(build, "libc", "**", "*.o"), recursive=True)
            if "sysstub_" not in os.path.basename(o)]
    if not objs:
        sys.exit("INCOMPLETE no libc objects; run scripts/build-libc.sh")
    out = subprocess.run([os.path.join(llvm, "llvm-nm"), "--no-sort"] + objs,
                         capture_output=True, text=True, check=True).stdout
    defined, undefined = set(), set()
    for ln in out.split("\n"):
        f = ln.split()
        if len(f) == 2 and f[0] == "U":   # a weak reference (w) may stay undefined: it reads as 0
            undefined.add(f[1])
        # isupper() keeps GLOBAL definitions only: llvm-nm spells a local symbol with a lowercase
        # letter (t, d, b) and a global with the uppercase one, and a local definition in one
        # object says nothing about whether the name is resolved for the archive as a whole.
        elif len(f) == 3 and f[1] not in ("U", "w") and f[1].isupper():
            defined.add(f[2])
    return defined, undefined - defined


def syscalls(fb):
    mk = open(os.path.join(fb, "sys/sys/syscall.mk")).read()
    return sorted({m.group(1) for m in re.finditer(r"(\w+)\.o", mk)})


def spellings(base, name):
    """The spellings to try for name, a spelling of base, in order of preference: the name itself,
    then the libc-internal ones, then the public one."""
    order = [name, "_" + base, "__sys_" + base, base]
    return [n for i, n in enumerate(order) if n not in order[:i]]


# Not a syscall and not libkernel's: exit() asks libSceSystemService to end the title (doc-38).
ELSEWHERE = {"sceSystemServiceLoadExec"}


def table():
    fb, build, llvm = env()
    ex = exports()
    defined, undefined = libc_symbols(build, llvm)
    rows = {}

    # ⚠ ONE ENTRY POINT PER SYSCALL, WHERE A PROGRAM MAY REPLACE IT. libkernel exports both `open`
    # and `_open`, and FreeBSD's libc calls the underscore spelling internally — 23 of its members do,
    # fopen among them. A program that replaces `open` (orbsdk anchors relative paths, because this
    # kernel refuses them) therefore did not replace what fopen calls, and fopen failed with EINVAL on
    # every relative path while stat on the same path succeeded. Measured with sonic3air and
    # OpenGothic on 2026-09-22, and it cost three console runs.
    #
    # So `_open` is a jump to `open` rather than an import of its own: whatever defines `open` — the
    # program, a correction, or libkernel's import stub when nothing else does — is what the whole
    # libc uses. `_stat`, `_lstat`, `_unlink` and `_rename` already work out this way, because
    # libkernel exports no underscore spelling of them.
    #
    # The cost, stated: FreeBSD's `_open` is the raw syscall and `open` is libthr's cancellation-point
    # wrapper around it, so a libc-internal open becomes a cancellation point here. Threads are
    # libkernel's (decision-9) and nothing in orbsdk cancels a thread.
    ROUTE_THROUGH_PUBLIC = {"_open": "open"}

    def decide(name, base, alts):
        if name in rows:
            return
        if name in defined:
            rows[name] = ("libc", "")
        elif name in ROUTE_THROUGH_PUBLIC and ROUTE_THROUGH_PUBLIC[name] in ex:
            rows[name] = ("thunk", ROUTE_THROUGH_PUBLIC[name])
        elif name in ex:
            rows[name] = ("libkernel", "")
        else:
            t = next((a for a in alts if a != name and a in ex), None)
            if t in defined:
                # The jump would land in the libc's own definition, not libkernel's.
                sys.exit(f"FAILED  {name} would jump to {t}, which the libc defines itself")
            rows[name] = ("thunk", t) if t else ("enosys", "")

    for s in syscalls(fb):
        for n in (s, "_" + s, "__sys_" + s):
            decide(n, s, spellings(s, n))
    for n in sorted(undefined):
        if n in rows:
            continue
        if n.startswith("_pthread_"):
            decide(n, n[1:], [n[1:]])
        elif n.startswith("__libc_"):
            b = n[len("__libc_"):]
            decide(n, b, [b, "_" + b])
        elif n.startswith("_") and n[1:] in ex:
            decide(n, n[1:], [n[1:]])
    # __orbsdk_* is excluded because those are this repository's own runtime names - the page hooks
    # and the ENOSYS landing pad - which the libc references weakly and liborbsdk-overrides defines.
    # They are not syscalls and libkernel does not export them, so without this every run reports
    # them as unresolved.
    left = sorted(n for n in undefined if n not in rows and n not in ex and n not in ELSEWHERE
                  and not n.startswith("__orbsdk_"))
    return rows, left


# ⚠ AN EXPORT IS NOT A WORKING CALL, AND THIS TABLE CANNOT TELL THE DIFFERENCE. It is built from what
# libkernel exports, which is a fact about the module's symbol table and nothing more. These names are
# `thunk` or `libkernel` rows above and still fail on hardware, so a reader who takes a row as a promise
# is misled — hence the list, rendered into the table where that reader is looking. Measured, with the
# run named; add to it only with a klog behind the claim.
NONFUNCTIONAL = [
    ("openat", "EPERM for every path, relative AND absolute, through a real dirfd "
               "(g1smoke-ORBS00007-atime-1537-20260923; ORB-67, ORB-82). There is no working "
               "directory-fd primitive on this console, so nothing can be built on it"),
    ("getcwd", "fails with EPERM (doc-6): __getcwd is enosys below, and the walk up .. needs openat and "
               "fstatat. getwd, realpath of a relative path and std::filesystem's current_path, absolute and "
               "canonical stand on it. A relative path given to open, stat, rename or unlink is still found, "
               "because orbis_paths.cpp anchors it; orb-86, doc-21"),
    ("fts_open", "not run on a console; it stands on fstatat, enosys below, and so do ftw and nftw. "
                 "opendir and std::filesystem's directory iterators do not; orb-86, doc-21"),
]


def render(rows):
    out = ["# orbsdk: the libc's syscall bottom. Generated by tools/libc-syscalls.py; do not edit. ORB-56, doc-21.",
           "# <name> <libc|libkernel|thunk|enosys> [target]",
           "#",
           "# ⚠ NON-FUNCTIONAL on this console, although the libc has it and a program links:"]
    for n, why in NONFUNCTIONAL:
        out.append(f"#   {n}: {why}")
    for n in sorted(rows):
        how, t = rows[n]
        out.append(f"{n} {how} {t}".rstrip())
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    rows, left = table()
    if left:
        print("FAILED  the libc needs names nothing provides: " + " ".join(left), file=sys.stderr)
        return 1
    text = render(rows)
    if a.check:
        if not os.path.exists(TAB) or open(TAB).read() != text:
            print("FAILED  runtime/libc/sys/syscalls.tab is out of date; run tools/libc-syscalls.py", file=sys.stderr)
            return 1
        print("ok      runtime/libc/sys/syscalls.tab")
        return 0
    os.makedirs(os.path.dirname(TAB), exist_ok=True)
    open(TAB, "w").write(text)
    count = {}
    for how, _ in rows.values():
        count[how] = count.get(how, 0) + 1
    print("wrote   runtime/libc/sys/syscalls.tab: " + ", ".join(f"{k} {v}" for k, v in sorted(count.items())))
    return 0


if __name__ == "__main__":
    sys.exit(main())

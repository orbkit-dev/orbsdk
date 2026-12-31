#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""The sysroot's ABI stamp: sixteen hex characters over usr/include and usr/lib, by path and content.

    abi-stamp.py <sysroot>

A portlib records the stamp of the sysroot that it was built on, and cmake/orbsdk.cmake refuses one with another stamp.
decision-17.
"""

import hashlib
import os
import sys


def stamp(sysroot):
    h = hashlib.sha256()
    for tree in ("usr/include", "usr/lib"):
        root = os.path.join(sysroot, *tree.split("/"))
        for d, _, fs in sorted(os.walk(root)):
            for f in sorted(fs):
                rel = os.path.relpath(os.path.join(d, f), root)
                # The tree's name is hashed too, so a path moving between include/ and lib/ shows up.
                with open(os.path.join(d, f), "rb") as fh:
                    h.update(f"{tree}/{rel}".encode() + b"\0" + hashlib.sha256(fh.read()).digest())
    return h.hexdigest()[:16]


def main(argv):
    if len(argv) != 2:
        print(__doc__.split("\n")[2].strip(), file=sys.stderr)
        return 2
    for tree in ("usr/include", "usr/lib"):
        d = os.path.join(argv[1], *tree.split("/"))
        if not os.path.isdir(d):
            print(f"no {tree} under {argv[1]}", file=sys.stderr)
            return 4
    print(stamp(argv[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

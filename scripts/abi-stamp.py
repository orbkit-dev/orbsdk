#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""The sysroot's ABI stamp: sixteen hex characters over usr/include and usr/lib, by path and content.

    abi-stamp.py <sysroot>

A portlib records the stamp of the sysroot it was built on, and cmake/orbsdk.cmake refuses a portlib
whose stamp is not the current one, so that no object outlives the interface it was compiled against.
See decision-17 for why it hashes whole files rather than something cleverer, and ORB-90 for why it
covers two trees rather than one.

⚠ It lives in its own file so that there is one definition. tests/portlibs/check.sh runs it against a
doctored copy of the sysroot to prove the stamp moves when a library appears or disappears, and a test
that reimplemented the hash would pass while drifting from the build.
"""

import hashlib
import os
import sys

# ⚠ Excluded, and it has to be: scripts/build-sysroot.sh appends the stamp to this file, so hashing it
# would make the stamp an input to itself. Everything else it contains is fixed text.
SKIP = {("usr/lib", os.path.join("cmake", "orbsdk", "orbsdk-config.cmake"))}


def stamp(sysroot):
    h = hashlib.sha256()
    for tree in ("usr/include", "usr/lib"):
        root = os.path.join(sysroot, *tree.split("/"))
        for d, _, fs in sorted(os.walk(root)):
            for f in sorted(fs):
                rel = os.path.relpath(os.path.join(d, f), root)
                if (tree, rel) in SKIP:
                    continue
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

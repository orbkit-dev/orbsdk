---
id: decision-17
title: 'Portlibs live in their own prefix, stamped with the sysroot ABI'
date: '2026-09-21 17:24'
status: accepted
---
## Context

Libraries a program links that are not orbsdk's own (SDL2, zlib, Mesa's GL and Vulkan archives) are
portlibs. The kit kept them in `ORBIS_PORTLIBS_DIR`, a prefix beside the SDK, and checked that prefix
against recipes with `orbis-portlib`. ORB-41 deleted that variable with the rest of the kit's path
ladder. Other devkits do one of four things: a separate prefix (devkitPro `portlibs/<platform>`,
ps2dev `ports`), install into the SDK's sysroot (vitasdk), build per project or on demand (Emscripten
ports, vcpkg, the NDK), or ship binary packages (devkitPro's pacman). orbsdk's sysroot is a build
artifact that `build-sysroot.sh` deletes and rebuilds, and its ABI has changed under existing builds
before (decision-16): Mesa built on the old headers linked cleanly with the new ones, which is why
Mesa's build carries an `.orbsdk` marker.

## Decision

Portlibs are installed in their own prefix, `build/portlibs` (`ORBSDK_PORTLIBS` in `scripts/env.sh`),
never into the sysroot. `cmake/orbsdk.cmake` puts it on `CMAKE_FIND_ROOT_PATH`, `CMAKE_PREFIX_PATH`
and `PKG_CONFIG_LIBDIR`, and makes it the default `CMAKE_INSTALL_PREFIX`.

The sysroot carries an ABI stamp: a hash of its headers. `tools/orbis-portlib.sh build` records the
stamp it built against beside each portlib. `cmake/orbsdk.cmake` stops the configure of any project
when a portlib in the prefix carries a different stamp, and says which ones to rebuild.

Recipes in `ports/` say how each portlib is built as well as what it installs; `orbis-portlib` builds
from them and checks the prefix against them. Mesa is a portlib like the others.

## Consequences

- The sysroot stays disposable, and SDK files and third-party files never share a directory.
- A change to any sysroot header, including a comment, marks every portlib stale; `orbis-portlib
  build --all` rebuilds them. That is the price of a check that cannot miss a layout change.
- The stamp covers the prefix as a whole: one stale portlib stops every consumer, including one that
  does not link it.
- A portlib installed by hand, without `orbis-portlib build`, has no stamp, and `orbis-portlib check`
  fails on it.
- No binary packages and no package server ([[decision-14]], local first).
- **What would reverse this**: [[decision-6]] landing. vcpkg owns its own installed trees and its own
  staleness rules, so `build/portlibs`, the recipes and the stamp become a triplet plus a binary cache
  (ORB-14, ORB-23). Until then this prefix is the catalogue.

## ⚠ A cost that surfaced on 2026-09-24, and it will surface again

The stamp hashes **every header by path and content**. So moving a comment block out of a header — which is
exactly what `CLAUDE.md` tells anyone to do with prose in source files — changes the stamp and invalidates
every portlib.

It happened twice in one change: ORB-77 deleted `sysroot/headers/orbis_timer.h` and trimmed 137 lines of
prose out of `sysroot/headers/orbis_mmap.h`, and the stamp went `eadcfd6820fbd47c` → `3b4ca6eaae62f515` →
`22d6c78163e86cb5`. `tests/sdk/check.sh` then failed, and ⚠ **the message it failed with was a red
herring**: cmake reported *"unable to find a build program corresponding to Ninja"*, which is a downstream
symptom of the toolchain file refusing at `orbsdk.cmake:131`. The real line was
`portlibs built on another sysroot ABI`, and it was only visible by running the `env -i` command by hand.

**This is not a defect and the design should not change.** Hashing after stripping comments would mean
running a stripper over 3144 headers, and getting it wrong once — a `//` inside a string, a comment inside a
macro — produces a stamp that misses a **real** change. A spurious rebuild is a much better failure than a
missed one.

**What to expect instead**: any documentation cleanup that touches a header in the sysroot costs a full
`tools/orbis-portlib.sh build --all`, including Mesa. Budget for it, and do not read the Ninja message as
the cause.

## ⚠ The other edge of the same rule, found in ORB-89 and closed in ORB-90

**What the stamp is a hash of, from 2026-09-24: `usr/include` **and** `usr/lib`, by path and content.** Before
that it was headers alone, and the definition below is the one that holds.

The gap was found by accident. Removing the `libfreetype.so` import stub took the sysroot from 509 import
libraries to 508 and the stamp **did not move** — it stayed `02c7405814c77052`, because `usr/lib` was not in
it. So the stamp was conservative in one direction only: a comment moved in a header invalidated every
portlib, while a library change that decides which archive `-lfoo` resolves to was invisible. A portlib built
while a sysroot stub answered its `-l` name kept a stamp that still looked current.

⚠ Nothing was wrong in ORB-89, and that was **luck, not design**: the headers moved in the same change, which
moved the stamp and forced the full rebuild anyway.

### The objection was cost, and it was measured rather than argued

The import stubs are regenerated on every sysroot build, so unstable output would move the stamp on every run
and rebuild Mesa for nothing. Three measurements, all 2026-09-24:

| question | answer |
|---|---|
| are two consecutive `build-sysroot.sh` runs byte-identical in `usr/lib`? | **yes** — `f0e2fdd9be0f11c2` both times, 527 files |
| do the archives embed anything per-run? | **no** — every member carries uid/gid `0/0` and timestamp `0`; `llvm-ar` is deterministic |
| what does hashing the extra 34 MB cost? | **0.13 s** |

So the objection did not hold, and the widening is in `scripts/abi-stamp.py` — its own file, so that the
build and `tests/portlibs/check.sh` cannot drift apart. The stamp went `02c7405814c77052` →
`393debbab2d58ffa`, and every portlib was rebuilt once, Mesa included.

### Two consequences that are not obvious

⚠ **`usr/lib/cmake/orbsdk/orbsdk-config.cmake` is excluded, and must be.** `build-sysroot.sh` appends
`ORBSDK_SYSROOT_ABI` to that file, so hashing it would make the stamp an input to itself. Everything else in
it is fixed text. `tests/portlibs/check.sh` keeps a control for the exclusion, because an exclusion nobody
tests is a hole.

⚠ **The stamp now differs between pass one and pass four of the build cycle** (doc-10), because pass one runs
before there is a `libc.a` or `libc++.a` to copy. The headers-only stamp made those two look interchangeable
and they never were: a sysroot with no C library is not the one a portlib was built on.

**What still does not cover itself by hashing**: whether a `-l` name is answered by two trees at once. That is
`tools/orbis-portlib.sh check`'s shadow rule, which compares names against the sysroot on every check. A hash
can say the sysroot changed; only the shadow rule can say the change created an ambiguity.

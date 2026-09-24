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

## ⚠ And the other edge of the same rule: the stamp says nothing about libraries

Measured 2026-09-24 in ORB-89. Removing the `libfreetype.so` import stub took the sysroot from 509 import
libraries to 508 and the stamp **did not move** — it stayed `02c7405814c77052`, because "every header by path
and content" is exactly what it hashes and `usr/lib` is not in it.

So the stamp is conservative in one direction only. A header change nobody cares about invalidates every
portlib; a **library** change that decides which archive `-lfoo` resolves to is invisible to it. A portlib
built while a sysroot stub answered its `-l` name keeps a stamp that looks current after the stub is gone,
and nothing says so.

Nothing was wrong in ORB-89 — the headers moved in the same change, which moved the stamp and forced the full
rebuild anyway — and that is luck, not design. What covers the gap today is
`tools/orbis-portlib.sh check`'s shadow rule, which compares `-l` names against the sysroot on every check
rather than trusting a hash.

**Widening the stamp to include `usr/lib` is affordable, and that was the open question.** The objection was
that the import stubs are regenerated on every sysroot build, so unstable output would move the stamp every
run and force a Mesa rebuild each time. Measured instead of assumed: two consecutive `build-sysroot.sh` runs
give byte-identical `usr/lib` trees (`f0e2fdd9be0f11c2` both times, 527 files). So the fix costs a hash over
`usr/lib` and no spurious rebuilds. It is not done here because ORB-89 was a licence task and widening the
stamp invalidates every portlib on the commit that does it — it wants its own task.

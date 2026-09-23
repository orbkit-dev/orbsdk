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

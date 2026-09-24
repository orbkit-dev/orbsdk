---
id: decision-28
title: FreeType becomes a portlib; Sony's is not offered
date: '2026-09-24 10:12'
status: accepted
---
## Context

97 FreeType headers ship in the sysroot, copied from the predecessor SDK's `include/`, and their licence
requires a `LICENSE.TXT` that travels with neither tree — not ours and not the predecessor's, because upstream
ships them without it. That is orbsdk's one live licence obligation (ORB-89, split out of ORB-66).

`scripts/build-sysroot.sh:85-88` justified keeping them with *"the two SDK libraries no portlib replaces
(freetype, stb) are the platform"*. Three options were available and none was free:

1. **vendor the FTL text** beside the headers — cheapest, and leaves them where decision-26 says they do not
   belong
2. **make FreeType a portlib** built from source like SDL2 and zlib
3. **drop them** — nothing links FreeType today

⚠ Option 3 looked free and is not: the headers declare **531** `FT_*` names and the `libSceFreeType.so` import
stub exports **239** of them, so deleting them removes the declared route to a platform module. That was the
reason not to take the cheap answer, and it forced the question the decision actually turns on.

## What was measured, 2026-09-24, before choosing

| question | answer |
|---|---|
| is there a `libSceFreeType.sprx` on this console? | ⚠ **no.** `/system/common/lib` has `libfreetype.sprx`, publishing module `libfreetype` |
| what does it export? | **44** `FT_*` names — exactly what the `libfreetype.so` stub carries, against 531 declared |
| does Sony's high-level font API depend on FreeType? | ⚠ **no.** `libSceFont` needs only `libkernel` and `libSceLibcInternal` |
| and the GPU font path? | `libSceFontGs` needs `libSceFont-module.prx` and `libSceGnmDriver.prx` — FreeType is not in that chain |
| what version are Sony's headers? | FreeType **2.5.1**, released November 2013 |
| does anything we build link FreeType? | **no** — `HAVE_FREETYPE` is `auto`, our build does not enable it, and `retroarch_orbis.elf` references 0 FreeType symbols |

The integration argument — that a self-compiled FreeType would cut us off from Sony's GPU font rendering —
was mine, and the measurement **refuted it**. That path runs through `libSceFont`/`libSceFontGs` and does not
touch FreeType.

## Decision

**FreeType becomes a portlib**, built from source into `build/portlibs` with its licence in
`portlibs/share/licenses/freetype/`, exactly as zlib's is today. The 97 headers leave the sysroot and
`libSceFreeType.so` is not offered as a route to anything.

⚠ **Both halves land in one change.** `tools/orbis-portlib.sh check`'s shadow rule fails while a path exists
in the sysroot and in a portlib prefix, which is ORB-74's whole point — so removing the sysroot copy and
adding the portlib cannot be separate commits.

And `scripts/build-sysroot.sh`'s comment stops calling FreeType the platform. By decision-26 it is a
**choice**: upstream FreeType is a font library a program may use, may replace, or may do without.
`libSceFont` is the platform, and it is untouched by this.

## Consequences

**What it buys.** The obligation is met by construction rather than by remembering to copy a file: a portlib
recipe stages the licence the way SDL2's and zlib's do, and a version bump carries it along. A current
FreeType instead of a 2013 one. And one fewer thing in the sysroot that is there only because the
predecessor put it there.

**What it costs.** A portlib recipe, with zlib as a dependency — which is already a portlib, so the ordering
exists. Anything that wanted to link `libfreetype.sprx` and save the static code must now carry its own copy.

⚠ **The real loss, stated narrowly.** Six Sony modules import `libSceFreeType`: `libSceFreeTypeHinter`,
`Ol`, `OptOl`, `Ot`, `SubFunc`, and `libSceFontFt`. Something provides it — most likely `libfreetype.sprx`
under a different module name. A port that wanted **those extensions** would need Sony's base, and a portlib
cannot give them: they are Sony-specific surface with no signatures in `nids/` and no public interface.

That loss is real, and it is **hypothetical and narrow** — nothing orbsdk builds wants them, and it is not
the "cut off from Sony's font stack" that it looked like before the chain was traced.

**What would reverse it.** A port that genuinely needs one of those six extension modules, with a measured
reason that its work cannot be done by a current FreeType. Not a preference for linking the system copy, and
not a wish to save the static size: a capability that only Sony's base provides. Nobody has named one.

## What implementing it found, and that this decision did not predict

Written after the work, 2026-09-24, because three of these change what the decision means in practice.

⚠ **The collision was on the library side, not the headers, and the header half is invisible to the
check.** FreeType installs under `include/freetype2/`, so the prefix's `freetype2/ft2build.h` and the
sysroot's `ft2build.h` are different paths — and `tools/orbis-portlib.sh check`'s shadow rule compares paths.
`#include <ft2build.h>` would have reached Sony's 2.5.1 while `-I.../freetype2` offered 2.14.3, which is the
SDL2 trap with no test watching it. What the check *did* catch is `libfreetype.so`: the import stub generated
from `nids/libfreetype.yaml` takes `-lfreetype` from the portlib's archive exactly as a `libc.so` would take
`-lc`. So `scripts/build-sysroot.sh` now passes `--exclude libfreetype` as well as `--exclude libc`. The NID
data stays in `nids/`: it is a measurement, and excluding a stub says what the sysroot offers, not what was
measured. `libSceFreeType` is untouched — `-lSceFreeType` collides with nothing.

⚠ **Removing the stub did not move the ABI stamp.** The sysroot went from 509 import libraries to 508 and the
stamp stayed `02c7405814c77052`, because decision-17's stamp hashes **headers only**. A portlib built while
`-lfreetype` still resolved to the stub would therefore keep a stamp that looks current. Nothing is wrong
today — the headers moved in the same change, so every portlib was rebuilt anyway — but the gap was real.
Filed as ORB-90 and closed the same day: the stamp covers `usr/lib` too, and decision-17 carries the
definition and the measurements.

⚠ **`find_package(freetype CONFIG REQUIRED)` alone does not work**, and the failure names a missing target
rather than zlib: upstream's exported config puts `$<LINK_ONLY:ZLIB::ZLIB>` in the target's interface with no
`find_dependency(ZLIB)` to define it. A consumer must find zlib first. pkg-config has no such gap —
`freetype2.pc` carries `Requires: zlib`. Both routes are built by `tests/portlibs/check.sh` section 4, which
exists because sections 1–3 would all pass on a portlib nothing can link.

**And one worry that measured away.** RetroArch's `qb/config.libs.sh` probes `freetype2` through pkg-config,
so making one appear in the prefix looked like it would silently enable FreeType in a port. It does not: the
orbsdk build runs `Makefile.orbis`, which never mentions FreeType and never runs `qb/configure`. ORB-89's own
"`HAVE_FREETYPE` is `auto`" was read from the path this port does not take.

Measured outcome, in the built archive rather than in the script: **0** FreeType headers and **0**
`libfreetype.so` under `sysroot/`, 57 headers plus the archive under `portlibs/`, and
`portlibs/share/licenses/freetype/` holding `LICENSE.TXT`, `FTL.TXT` and `GPLv2.TXT`. `sysroot/NOTICE.md`
mentions FreeType **0** times, because there is no longer an obligation for it to state.

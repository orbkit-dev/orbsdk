---
id: decision-26
title: 'The sysroot carries the platform, a portlib carries the choice'
date: '2026-09-23 11:32'
status: accepted
---
## Context

The sysroot carried two libraries that a portlib already supersedes, and a build could use either
without saying which. Measured 2026-09-23 (ORB-74, doc-10):

| in both trees | sysroot | portlib | identical |
|---|---|---|---|
| `SDL2/` — 82 headers | SDL 2.0.9, from the OpenOrbis SDK | SDL 2.32.10, `ports/libraries/sdl2.recipe` | 0 of 82 |
| `EGL/`, `GLES2/`, `KHR/` — 7 headers | the SDK's Khronos headers | Mesa 26.3.0-devel's | 0 of 7 |
| `libSDL2.a` | 2 758 916 bytes | 1 883 190 bytes | — |

**The two trees are not equally reachable, and that is what made it a defect rather than duplication.**
`usr/include` is on the default include path because of `--sysroot`, and `usr/lib` on the default
library path. A portlib arrives only as an `-I` and a `-L`, put there by `find_package` or
`pkg-config`. So `find_package(SDL2)` got 2.32.10 and was right, while `#include <SDL2/SDL.h>` with
`-lSDL2` got 2.0.9, compiled clean, linked clean, and carried 23 minor versions of struct and enum
drift into the image with nothing to say so. Each existing check had a reason to miss it: the ABI
stamp (decision-17) hashes `usr/include` and both trees were complete; `orbsdk_verify()` checks libc
facts; a recipe's `resolves:` assertion checks that a package's paths are *inside* the prefix, which
they were.

## Decision

**The sysroot carries what the platform is. A portlib carries what a program chooses.** A library that
a portlib provides is not in the sysroot, in either tree, even when the SDK ships one.

So the SDK header layer keeps `orbis/` (Sony's API), `freetype`, `stb` and `ft2build.h` — no portlib
replaces those — and loses `EGL`, `GLES2`, `KHR` and `SDL2`. `usr/lib` takes nothing from the SDK at
all: `libSDL2.a`, `libSDL2main.a` and `libSDL2_image.a` are gone.

`tools/orbis-portlib.sh check --all` enforces it **by path, not by name**, because the next collision
will not be SDL's: a file under the prefix's `include/` that also exists under the sysroot's
`usr/include` is a failure, and so is a `lib*.a` in the prefix whose `-l` name resolves in the sysroot
— as an archive or as one of the 509 import stubs, since a `.so` takes `-lfoo` from a `libfoo.a` as
surely as another archive would.

The alternatives, and why not:

- **Keep both and let the check only warn.** This is what the sysroot effectively did, and it held for
  months because SDL 2.0.9 and 2.32.10 both compile. A warning that fires on every check is read once.
- **Put the prefix's `include/` on the default search path so the newer copy wins.** It reverses the
  symptom and keeps the ambiguity: two trees would still answer, and a portlib would become mandatory
  for every build, including the ones that need no portlib at all.

## Consequences

**A port must now ask by name.** `#include <SDL2/SDL.h>` with `-lSDL2` and nothing else no longer
compiles — `fatal error: 'SDL2/SDL.h' file not found` — and that is the point: the failure is at the
first header rather than in a struct layout at run time. `find_package(SDL2)` and `pkg-config sdl2`
are unaffected and were already what every build in this tree uses.

**`SDL_image` and `SDL_ttf` have no headers and no library any more.** They came only from the SDK, the
SDL2 portlib does not build them, and no port in this repository or in the four forks references
either. If one needs them, the answer is a portlib recipe, not the SDK's 2.0.9 pair.

**The sysroot ABI stamp changed** — `228f180f141b14b9` to `eadcfd6820fbd47c` — because it hashes every
header and 94 files left. Every portlib was therefore rebuilt, which is the stamp working as designed
(decision-17): Mesa and SDL2 both build without the SDK's Khronos headers on the include path, which
is also the evidence that neither was quietly compiling against them.

**The next collision is already visible, and the check will name it.** `freetype` stays in the sysroot
as the platform's: 48 SDK headers with a real Sony module behind them, `libfreetype.so`, generated from
`nids/libfreetype.yaml`. That is the correct arrangement *today* — and the day a `freetype` portlib is
built, `check --all` will fail on 48 headers and on `-lfreetype` resolving to the import stub. The
answer then is this decision, not an exception: the portlib wins and the SDK's headers come out,
because a program that links Sony's module and a program that links its own FreeType must not be
compiling against one set of declarations.

**What would reverse this:** a consumer that needs a library the SDK ships and no portlib can build.
Then the SDK's copy comes back — and it comes back *as a portlib recipe*, so that one tree still answers
one question, rather than as a second copy in the sysroot.

Written for ORB-74. The layout and the measurement are in doc-10; the prefix and the ABI stamp in
doc-13.

---
id: doc-10
title: 'The sysroot: layout, header merge and the layer trap'
type: specification
created_date: '2026-09-21 13:40'
updated_date: '2026-09-23 11:31'
---
ORB-11. The sysroot is a build artifact: `scripts/build-sysroot.sh` writes `build/sysroot/`. There is
one ABI (decision-16). The repository keeps only its sources — `sysroot/headers`, `sysroot/ldscripts`,
`sysroot/patches/freebsd` and `sysroot/freebsd-headers.txt`, the manifest naming which FreeBSD file
becomes which sysroot header (doc-20). Consumers compile with `--sysroot` and nothing else:
`cmake/orbsdk.cmake` sets `CMAKE_SYSROOT`, and the smoke test has `--sysroot`.

## Layout

```
build/sysroot/
  .orbsdk-sysroot                marker; the toolchain refuses a sysroot without it
  .orbsdk-abi                    the ABI stamp, a hash of usr/include (decision-17, doc-13)
  NOTICE.md                      where each part of the sysroot comes from, and under what terms
  usr/include/                   merged headers (below)
  usr/include/c++/v1/            orbsdk's libc++ 22 headers, where the FreeBSD driver looks
  usr/lib/libc.a, libm.a, libstdthreads.a    orbsdk's, from FreeBSD 11 source (ORB-18, ORB-58, doc-20)
  usr/lib/*.so                   the 509 import stubs generated from nids/ (ORB-12, doc-18)
  usr/lib/libc++.a, libc++abi.a, libc++experimental.a, libunwind.a   orbsdk's (decision-2)
  usr/lib/libclang_rt.builtins-x86_64.a      the compiler's own calls, e.g. __divti3 (decision-20)
  usr/lib/libpthread.a, libdl.a, librt.a     empty archives; the functions are libkernel's or the
                                             libc's, and -lpthread still has to link (doc-20)
  usr/lib/liborbis-compat.a      the nine corrections the C library does not do (decision-20, doc-11)
  usr/lib/crt1.o, crtlib.o                   orbsdk's crt, runtime/crt (ORB-36, doc-19)
  usr/lib/liborbis.a             the platform library, linked with -lorbis (ORB-40)
  usr/lib/ldscripts/orbis.ld     doc-9
  usr/lib/pkgconfig/orbsdk.pc, orbsdk-module.pc    the executable and module links (doc-15, doc-16)
  usr/lib/cmake/orbsdk/orbsdk-config.cmake   ORBSDK_SYSROOT_ABI, read by cmake/orbsdk.cmake
```

The SDK's own libc++ 11 (headers and archives) and its crt objects (GPL-3.0) are left out.

## The build order is a cycle, broken by three passes of one script

Since the C library became orbsdk's own (ORB-18) the order is not a line. This script needs a C
library and a C++ runtime; the C library is compiled against this sysroot's headers; the C++ runtime
is compiled against those headers and that C library. So:

```sh
scripts/build-sysroot.sh     # headers, the crt, the driver and its config files
scripts/build-libc.sh        # libc.a, libm.a, libstdthreads.a, on those headers
scripts/build-sysroot.sh     # the same with the C library in it, which the C++ runtime is compiled against
scripts/build-runtimes.sh    # libc++, libc++abi, libunwind, compiler-rt's builtins, liborbis
scripts/build-sysroot.sh     # the whole sysroot
```

`scripts/build-sdk.sh` runs these five. Over an earlier build the middle pass changes nothing, so leaving it out is
noticed only in a checkout without a build directory.

`build-sysroot.sh` therefore **skips what is missing** instead of refusing to run, and names it at the
end (`note this sysroot has no ...; run it, then this script again`). The crt is built here rather than
by `build-runtimes.sh`, because it is freestanding — it needs the compiler and nothing from the
sysroot — so the first pass can already produce it, which is what lets a program link at all.

## How the headers are merged

The layers, highest first:

1. `sysroot/headers`: orbsdk's own headers (ORB-39)
2. `runtime/liborbis/include`: liborbis's headers (ORB-40)
3. FreeBSD 11's headers from the pinned source, with the patches in `sysroot/patches/freebsd` (ORB-18, doc-20)
4. the SDK's non-libc directories: `orbis/`, `freetype`, `stb`, `ft2build.h` — and nothing a portlib
   supersedes, which is the second trap below

For each relative path, the highest layer that has the file wins. Every `#include_next <X>` in the
winning file is replaced by the text of `X` resolved from the layers below it, recursively. The result
is one file per header, with no `#include_next`, and the build fails if one survives. On 2026-09-21
this merged 7 chains; since ORB-18, one (the IME Dialog correction).

The inlined text keeps each layer's own include guard, so a merged file nests guards the way the chain
did at compile time.

## ⚠ The trap: a build that names a layer again

If a target adds `-I<overlay>/include`, the overlay's wrapper header is found first. Its
`#include_next` then lands on the merged copy, and inside it the overlay's own guard is already
defined, so the libc part of the file is skipped. With `stdlib.h`, `malloc` became undeclared.
`orbis-compat/optional` (the `ps4-app` library that hello uses) did exactly this with
`target_include_directories(... PUBLIC .../include)`.

Until ORB-41 `cmake/orbsdk.cmake` dropped such include directories through a `CMAKE_PROJECT_INCLUDE`
hook. Since ORB-41 `ps4-app`, `vkloader` and the examples are orbsdk's and name no layer tree, the
hook is deleted, and `orbsdk_verify()` (doc-12) fails the configure of a project that puts another
header tree ahead of the sysroot.

## ⚠ A build directory that outlives a sysroot change

The sysroot's path never changes; only what is inside it does. Neither meson nor CMake can see that:

- CMake keeps **cached configure answers**. OpenGothic's dmusic asks "does this platform have
  `<threads.h>`", which musl answered yes and FreeBSD answers no; the cached yes made it compile
  `#include <threads.h>` against headers that no longer have it.
- meson and CMake both keep **objects**. Mesa relinked 1209 objects compiled against musl's struct
  layouts and reported success.

Both are silent, and both produce an image that links. `scripts/stale-build.sh` compares the sysroot's
ABI stamp (decision-17 — a hash of every header by path and content) with a stamp in the build
directory and removes the directory when they differ; `tests/*/build.sh` call it, and
`tools/orbis-portlib.sh` does the same for a recipe's `build-dir:`.

## ⚠ The second trap: the sysroot answering for a portlib

Layer 4 once also carried `EGL`, `GLES2`, `KHR` and `SDL2`, and `usr/lib` carried the SDK's
`libSDL2.a`, `libSDL2main.a` and `libSDL2_image.a`. Every one of those headers had a newer copy in
`build/portlibs`. Measured 2026-09-23, before ORB-74 removed them:

| in both trees | the sysroot had | the portlib has | identical files |
|---|---|---|---|
| `SDL2/` — 82 headers | SDL 2.0.9, from the SDK | SDL 2.32.10, `ports/sdl2.recipe` | 0 of 82 |
| `EGL/`, `GLES2/`, `KHR/` — 7 headers | the SDK's Khronos headers | Mesa 26.3.0-devel's | 0 of 7 |
| `libSDL2.a` | 2 758 916 bytes, the SDK's | 1 883 190 bytes, ours | — |

**Why it is a trap and not merely duplication: the two trees are not equally reachable.** The
sysroot's `usr/include` is on the default include path because of `--sysroot`, and its `usr/lib` on
the default library path. A portlib's `include/` and `lib/` reach a compile only as an `-I` and a
`-L`, put there by `find_package` or `pkg-config`. So a project that asked by name got 2.32.10 and was
correct, and a project that wrote `#include <SDL2/SDL.h>` and `-lSDL2` got 2.0.9 — compiled clean,
linked clean, and carried 23 minor versions of struct and enum drift into the image.

Nothing detected it, and each check had a reason: the ABI stamp hashes `usr/include`, and both trees
were complete and hashed consistently; `orbsdk_verify()` (doc-12) checks libc facts; the recipe's
`resolves:` assertion checks that a package's paths are *inside* the prefix, which they were. Only a
version macro told the two apart.

**The rule.** The sysroot carries what the platform *is*; a portlib carries what a program *chooses*.
Sony's API and the SDK libraries no portlib replaces (`freetype`, `stb`) are the platform. SDL and GL
are a choice, and a choice has one source.

`tools/orbis-portlib.sh check --all` enforces it by path, not by name, because the next collision will
not be SDL's: any file under the prefix's `include/` that also exists under the sysroot's
`usr/include`, and any `lib*.a` in the prefix whose `-l` name also resolves in the sysroot, is a
failure. The sysroot's own `.so`-over-`.a` check in `build-sysroot.sh` is the same test one tree
earlier. See decision-26.

## Checks

- `abi/check.sh` compiles the header-state assertions through `--sysroot=build/sysroot`, which must pass. Its negative controls take one correction away at a time, a file from a copy of `sysroot/headers` or a patch reversed on a copy of the staged FreeBSD headers, and each must fail on what it corrects. Until decision-16 a wide sysroot served as the negative control.
- `build-sysroot.sh` ends by compiling a probe: `sizeof(mode_t) == 2`, and `SIGUSR1 == 30`.
- `tools/orbis-portlib.sh check --all` fails if the sysroot shadows any portlib path (above). On the
  tree ORB-74 fixed it reported 89 headers and one archive; it now reports nothing shadowed.
- The smoke test built with `--sysroot` defines exactly the same 5064 symbols as the flag-built binary.
- On the console, 2026-09-21: the smoke test, hello and triangle (g1-smoke-sysroot, sysroot-hello and sysroot-triangle klogs).

## Every orbsdk build uses it

Since ORB-38, the smoke test (`--sysroot`), the examples, Mesa and OpenGothic all build on the sysroot.
Three consequences worth knowing:

- liborbis, which holds the kit runtime since ORB-40, is built by `scripts/build-runtimes.sh`, not by CMake. CMake's compiler check links an executable, and the forced corrections need `orbis_log` from liborbis, so liborbis must exist before the first configure.
- Mesa is a portlib since ORB-46: `ports/orbis-mesa.sh` generates its own meson cross file from the sysroot, and the result is installed into `build/portlibs` (doc-13).
- `cmake/orbsdk-runtimes.cmake`, which wrapped the kit's toolchain file and rewrote its flag strings, is deleted.

## The link

`-Wl,-u,<name>` once per override, then
`-lorbis-compat -lorbis -lc++ -lc++abi -lunwind -lm -lstdthreads -lc -lclang_rt.builtins-x86_64
-lkernel --push-state --as-needed -lSceRandom -lSceSysmodule --pop-state crt1.o`, with
`-z nodynamic-undefined-weak` so that a weak reference nothing provides reads as 0 rather than becoming
an import (doc-21). decision-20 owns why each override is forced with `-u` rather than
`--whole-archive`; doc-16 has the config file that writes it out, doc-15 the module's version of it.

What is specific to this sysroot: **liborbis is an ordinary archive**, so a member is linked only when
something names it. The corrections name `orbis_log`, `orbis_log_enabled`, `orbis_env_get` and
`orbis::timerProbe`, so `orbis_log`, `orbis_env` and `orbis_timer` are always linked;
`build-runtimes.sh` fails if a correction needs an `orbis_*` name that neither archive defines. The kit
runtime's `ime` and `data` members need the `SceIme`, `SceCommonDialog`, `SceUserService` and
`SceSysmodule` stubs, which the program that calls them links. `-lm` and `-lstdthreads` are there
although a FreeBSD program has to ask for them, and `libclang_rt.builtins-x86_64.a` because the
compiler emits calls no C library has (`__divti3` for libc++'s filesystem clock).

## The musl era, and where its entries went

⚠ **Five entries a reader may go looking for are gone. They are named here so that the search ends in
an answer rather than in nothing.** `usr/lib/libc.a` was the SDK's musl and `*.so` were copied from it —
ORB-12 generates the stubs from `nids/` and ORB-18/ORB-58 build the C library from FreeBSD source.
`liborbsdk-signal.a` (ORB-34), `liborbsdk-transitional.a` (lstat, fstatat and path anchoring, doc-6)
and `usr/lib/libc16/libc16_*.o` were all deleted in ORB-58, because FreeBSD's signal numbers are the
kernel's, `stat`/`lstat` are the libc's over libkernel, and there is no 16-bit `wchar_t` left to rename
around (doc-11's "What the FreeBSD libc took over"). `sysroot/transitional`, a source directory listed
here until 2026-09-23, went the same way: its two files moved into `runtime/libc-fixes` in ORB-39 and
were deleted when the C library took their work over.

Until ORB-18 the third header layer was the SDK's whole `include/`, musl's headers, and
`sysroot/headers` held the corrections that made them the kernel's; those are gone with musl.

`orbsdk-config.cmake` also announced a "whole-archive set". `ORBSDK_SYSROOT_WHOLE_ARCHIVE` is still
written but is empty, and nothing reads it; it stays only as the interface, because decision-20
replaced `--whole-archive` with one `-Wl,-u,<name>` per override.

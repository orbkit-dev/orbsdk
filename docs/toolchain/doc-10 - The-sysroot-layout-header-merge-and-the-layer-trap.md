---
id: doc-10
title: 'The sysroot: layout, header merge and the layer trap'
type: specification
created_date: '2026-09-21 13:40'
updated_date: '2026-12-31 12:00'
---
The sysroot is a build artifact: `scripts/build-sdk.sh` writes `build/sysroot/`, or `build/prospero/sysroot/` for the
PlayStation 5. There is one ABI for each console (decision-16, decision-29). The repository keeps only the sources:
`sysroot/headers`, `sysroot/ldscripts`, `sysroot/patches`, and the two lists of headers, `sysroot/freebsd-headers.txt`
(doc-20) and `sysroot/orbis-headers.txt`. A program compiles with the driver of doc-16 and names no path of the sysroot.

## Layout

```
build/sysroot/
  .orbsdk-sysroot                marker of a complete sysroot; the toolchain refuses one without it
  .orbsdk-abi                    the ABI stamp, a hash of usr/include (decision-17, doc-13)
  NOTICE.md                      where each part comes from, and its licence
  sce_module/                    the modules that a package ships (doc-12)
  usr/include/                   the headers, in layers (below)
  usr/include/c++/v1/            libc++'s headers, where the FreeBSD driver looks
  usr/lib/libc.a, libm.a, libstdthreads.a    from FreeBSD 11's source (doc-20)
  usr/lib/*.so                   the import stubs, generated from nids/ (doc-18)
  usr/lib/libc++.a, libc++abi.a, libc++experimental.a, libunwind.a   from the pinned LLVM (decision-2)
  usr/lib/libclang_rt.builtins-x86_64.a      the calls that the compiler makes, e.g. __divti3 (decision-20)
  usr/lib/libpthread.a, libdl.a, librt.a     empty; the functions are in libkernel or the libc
  usr/lib/liborbsdk-overrides.a  the functions that replace the C library's or libkernel's (decision-20, doc-11)
  usr/lib/liborbis.a             the platform library
  usr/lib/crt1.o, crtlib.o       the crt (doc-19)
  usr/lib/ldscripts/<console>.ld the linker script (doc-9)
```

## The build is four steps

`scripts/build-sdk.sh` runs each once. A step puts its result in the sysroot, and the next one uses it from there:

| step | what it adds | what it needs |
|---|---|---|
| `build-sysroot.sh` | the headers, the import stubs, the crt, the linker script, and the driver in `bin/` (`build-driver.sh`) | the pinned sources |
| `build-libc.sh` | `libc.a`, `libm.a`, `libstdthreads.a` | the driver and the headers |
| `build-runtimes.sh` | the C++ libraries, the builtins, `liborbsdk-overrides.a`, `liborbis.a` | the C library |
| `finish-sysroot.sh` | `sce_module`, `NOTICE.md`, the ABI stamp, the marker, and the checks | all of it |

`build-sdk.sh --from libc` or `--from runtimes` keeps what the earlier steps made. The marker is removed at the start and
written at the end, so a build that stops halfway leaves a sysroot that nothing accepts.

Until 2026-12-31 this was five steps, three of them the same script, because that script assembled the sysroot from the
results of the others and had to run again after each.

## The headers are layers

Each layer is copied over the one before it, so the last one that has a file wins:

1. Sony's API: OpenOrbis's `orbis/` and `stb/` on the PlayStation 4, orbabi's `prospero/` on the PlayStation 5
2. FreeBSD 11's headers from the pinned source, with the patches in `sysroot/patches/freebsd`
3. `runtime/liborbis/include`
4. `sysroot/headers`; its `orbis/` directory corrects OpenOrbis's headers and is for the PlayStation 4 only

A header replaces the one below it whole. One needs the text that it replaces, `orbis/_types/ime_dialog.h`: the original is
installed beside it as `ime_dialog_sdk.h`.

A project must not put another header tree ahead of the sysroot. `orbsdk_verify()` (doc-12) fails its configure.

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
failure. The check in `finish-sysroot.sh` for a `.so` that hides an `.a` is the same test one tree
earlier. See decision-26.

## Checks

- `abi/check.sh` compiles the header-state assertions through `--sysroot=build/sysroot`, which must pass. Its negative controls take one correction away at a time, a file from a copy of `sysroot/headers` or a patch reversed on a copy of the staged FreeBSD headers, and each must fail on what it corrects. Until decision-16 a wide sysroot served as the negative control.
- `finish-sysroot.sh` compiles a probe: `sizeof(mode_t) == 2`, `SIGUSR1 == 30`, 16 KiB pages. For the PlayStation 5 it
  compiles `abi/prospero_abi.h` against the headers (doc-34).
- `tools/orbis-portlib.sh check --all` fails if the sysroot shadows any portlib path (above). On the
  tree ORB-74 fixed it reported 89 headers and one archive; it now reports nothing shadowed.

## The link

doc-16 has the config file that holds the link, decision-20 why each override is forced with `-u`, and doc-15 what a module's
link has instead. Three things belong to the sysroot:

- **liborbis is an ordinary archive**, so a member is linked only when something names it. The overrides name `orbis_log`,
  `orbis_env_get` and others, so those members are in every program.
- `-lm` and `-lstdthreads` are in the link although a FreeBSD program has to ask for them, and the builtins because the
  compiler emits calls that no C library has.
- `-z nodynamic-undefined-weak` makes a weak reference that nothing provides 0, and not an import (doc-21).

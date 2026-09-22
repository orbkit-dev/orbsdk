---
id: doc-10
title: 'The sysroot: layout, header merge and the layer trap'
type: specification
created_date: '2026-09-21 13:40'
updated_date: '2026-09-21 17:32'
---
ORB-11. The sysroot is a build artifact: `scripts/build-sysroot.sh` writes `build/sysroot/`. There is one ABI (decision-16). The repository keeps only its sources: `sysroot/headers`, `sysroot/ldscripts`, `sysroot/transitional`. Consumers compile with `--sysroot` and nothing else: `cmake/orbsdk.cmake` sets `CMAKE_SYSROOT`, and the smoke test has `--sysroot`.

## Layout

```
build/sysroot/
  .orbsdk-sysroot                marker; the toolchain refuses a sysroot without it
  .orbsdk-abi                    the ABI stamp, a hash of usr/include (decision-17, doc-13)
  usr/include/                   merged headers (below)
  usr/include/c++/v1/            orbsdk's libc++ 22 headers, where the FreeBSD driver looks
  usr/lib/libc.a, *.so           the SDK's libc and libkernel/Sce* import stubs
  usr/lib/libc++.a, libc++abi.a, libunwind.a        orbsdk's (decision-2)
  usr/lib/liborbsdk-signal.a     ORB-34
  usr/lib/liborbsdk-transitional.a   lstat, fstatat, path anchoring (doc-6)
  usr/lib/liborbis-compat.a      the overlay's corrections, without orbis_stat.o (decision-16)
  usr/lib/libc16/libc16_*.o      the overlay's 16-bit wchar objects
  usr/lib/crt1.o, crtlib.o                   orbsdk's crt, runtime/crt (ORB-36, doc-19)
  usr/lib/liborbis.a             the platform library, linked with -lorbis (ORB-40)
  usr/lib/ldscripts/orbis.ld     doc-9
  usr/lib/pkgconfig/orbsdk.pc    the link, for pkg-config consumers
  usr/lib/cmake/orbsdk/orbsdk-config.cmake   ABI and whole-archive set, read by cmake/orbsdk.cmake
```

The SDK's own libc++ 11 (headers and archives) and its crt objects (GPL-3.0) are left out.

## How the headers are merged

The layers, highest first:

1. `sysroot/headers`: orbsdk's own headers (ORB-39)
2. `runtime/liborbis/include`: liborbis's headers (ORB-40)
3. FreeBSD 11's headers from the pinned source, with the patches in `sysroot/patches/freebsd` (ORB-18, doc-20)
4. the SDK's non-libc directories: `orbis/`, `EGL`, `GLES2`, `KHR`, `SDL2`, `freetype`, `stb`, `ft2build.h`

Until ORB-18 the third layer was the SDK's whole `include/`, musl's headers, and `sysroot/headers` held the corrections that made them the kernel's; those are gone with musl.

For each relative path, the highest layer that has the file wins. Every `#include_next <X>` in the winning file is replaced by the text of `X` resolved from the layers below it, recursively. The result is one file per header, with no `#include_next`, and the build fails if one survives. On 2026-09-21 this merged 7 chains; since ORB-18, one (the IME Dialog correction).

The inlined text keeps each layer's own include guard, so a merged file nests guards the way the chain did at compile time.

## The trap: a build that names a layer again

If a target adds `-I<overlay>/include`, the overlay's wrapper header is found first. Its `#include_next` then lands on the merged copy, and inside it the overlay's own guard is already defined, so the libc part of the file is skipped. With `stdlib.h`, `malloc` became undeclared. `orbis-compat/optional` (the `ps4-app` library that hello uses) does exactly this with `target_include_directories(... PUBLIC .../include)`.

Until ORB-41, `cmake/orbsdk.cmake` dropped such include directories through a `CMAKE_PROJECT_INCLUDE` hook (`cmake/orbsdk/strip-tree-includes.cmake`). Since ORB-41 `ps4-app`, `vkloader` and the examples are orbsdk's and name no layer tree, and the hook is deleted. `orbsdk_verify()` (doc-12) now fails the configure of a project that puts another header tree ahead of the sysroot.

## Checks

- `abi/check.sh` compiles the header-state assertions through `--sysroot=build/sysroot`, which must pass. Its negative controls take one correction away at a time, a file from a copy of `sysroot/headers` or a patch reversed on a copy of the staged FreeBSD headers, and each must fail on what it corrects. Until decision-16 a wide sysroot served as the negative control.
- `build-sysroot.sh` ends by compiling a probe: `sizeof(mode_t) == 2`, and `SIGUSR1 == 30`.
- The smoke test built with `--sysroot` defines exactly the same 5064 symbols as the flag-built binary.
- On the console, 2026-09-21: the smoke test, hello and triangle (g1-smoke-sysroot, sysroot-hello and sysroot-triangle klogs).

## Every orbsdk build uses it

Since ORB-38, the smoke test (`--sysroot`), the examples, Mesa and OpenGothic all build on the sysroot:

- liborbis, which holds the kit runtime since ORB-40, is built by `scripts/build-runtimes.sh`, not by CMake. CMake's compiler check links an executable, and the whole-archive members need `orbis_log` from liborbis, so liborbis must exist before the first configure.
- Mesa is a portlib since ORB-46: `ports/orbis-mesa.sh` generates its own meson cross file from the sysroot, and the result is installed into `build/portlibs` (doc-13).
- `tests/opengothic` builds with `cmake/orbsdk.cmake`.

`cmake/orbsdk-runtimes.cmake`, which wrapped the kit's toolchain file and rewrote its flag strings, is deleted. The build order is: `scripts/build-runtimes.sh`, then `scripts/build-sysroot.sh`, then everything else.

## The link

`-Wl,--whole-archive -lorbis-compat -lorbsdk-signal -lorbsdk-transitional -Wl,--no-whole-archive`, the libc16 objects, then `-lorbis -lc++ -lc++abi -lunwind -lc -lkernel crt1.o`. The whole-archive members are corrections that nothing names. liborbis is an ordinary archive: a member is linked when something names it. The corrections name `orbis_log`, `orbis_log_enabled`, `orbis_env_get` and `orbis::timerProbe`, so `orbis_log`, `orbis_env` and `orbis_timer` are always linked; `build-runtimes.sh` fails if a correction needs an `orbis_*` name that neither archive defines. The kit runtime's `ime` and `data` members need the `SceIme`, `SceCommonDialog`, `SceUserService` and `SceSysmodule` stubs, which the program that calls them links.

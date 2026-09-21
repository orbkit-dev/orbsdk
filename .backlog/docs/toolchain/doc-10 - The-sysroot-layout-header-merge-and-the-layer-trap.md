---
id: doc-10
title: 'The sysroot: layout, header merge and the layer trap'
type: specification
created_date: '2026-09-21 13:40'
updated_date: '2026-09-21 14:00'
---
ORB-11. The sysroot is a build artifact: `scripts/build-sysroot.sh` writes `build/sysroot/`. There is one ABI (decision-16). The repository keeps only its sources: `sysroot/headers`, `sysroot/ldscripts`, `sysroot/transitional`. Consumers compile with `--sysroot` and nothing else: `cmake/orbsdk.cmake` sets `CMAKE_SYSROOT`, and the smoke test has `--sysroot`.

## Layout

```
build/sysroot/
  .orbsdk-sysroot                marker; the toolchain refuses a sysroot without it
  usr/include/                   merged headers (below)
  usr/include/c++/v1/            orbsdk's libc++ 22 headers, where the FreeBSD driver looks
  usr/lib/libc.a, *.so           the SDK's libc and libkernel/Sce* import stubs
  usr/lib/libc++.a, libc++abi.a, libunwind.a        orbsdk's (decision-2)
  usr/lib/liborbsdk-signal.a     ORB-34
  usr/lib/liborbsdk-transitional.a   lstat, fstatat, path anchoring (doc-6)
  usr/lib/liborbis-compat.a      the overlay, without orbis_stat.o (decision-16)
  usr/lib/libc16/libc16_*.o      the overlay's 16-bit wchar objects
  usr/lib/crt1.o, crti.o, crtn.o, crtlib.o   the overlay's MIT crt (ORB-5; ORB-36 replaces it)
  usr/lib/liborbis-runtime.a     the kit runtime, when tests/kit-runtime/build.sh has run for that ABI
  usr/lib/ldscripts/orbis.ld     doc-9
  usr/lib/pkgconfig/orbsdk.pc    the link, for pkg-config consumers
  usr/lib/cmake/orbsdk/orbsdk-config.cmake   ABI and whole-archive set, read by cmake/orbsdk.cmake
```

The SDK's own libc++ 11 (headers and archives) and its crt objects (GPL-3.0) are left out.

## How the headers are merged

The layers, highest first:

1. `sysroot/headers`
2. the overlay's `include/`
3. the SDK's `include/`
4. the kit runtime's header directories

For each relative path, the highest layer that has the file wins. Every `#include_next <X>` in the winning file is replaced by the text of `X` resolved from the layers below it, recursively. The result is one file per header, with no `#include_next`, and the build fails if one survives. On 2026-09-21 this merged 7 chains.

The inlined text keeps each layer's own include guard, so a merged file nests guards the way the chain did at compile time.

## The trap: a build that names a layer again

If a target adds `-I<overlay>/include`, the overlay's wrapper header is found first. Its `#include_next` then lands on the merged copy, and inside it the overlay's own guard is already defined, so the libc part of the file is skipped. With `stdlib.h`, `malloc` became undeclared. `orbis-compat/optional` (the `ps4-app` library that hello uses) does exactly this with `target_include_directories(... PUBLIC .../include)`.

`cmake/orbsdk.cmake` therefore installs `cmake/orbsdk/strip-tree-includes.cmake` through `CMAKE_PROJECT_INCLUDE`. At the end of each directory, it drops any include directory that resolves to the overlay's or the SDK's include tree, and it says so in the configure log. This is transitional: the overlay's `optional/` moves into orbsdk in ORB-22 and stops naming its tree.

## Checks

- `abi/check.sh` compiles the header-state assertions through `--sysroot=build/sysroot`, which must pass. Its negative controls take one correction out of a copy of `sysroot/headers` at a time (`bits/alltypes.h`, `signal.h`), and each must fail on what that file corrects. Until decision-16 a wide sysroot served as the negative control.
- `build-sysroot.sh` ends by compiling a probe: `sizeof(mode_t) == 2`, and `SIGUSR1 == 30`.
- The smoke test built with `--sysroot` defines exactly the same 5064 symbols as the flag-built binary.
- On the console, 2026-09-21: the smoke test, hello and triangle (g1-smoke-sysroot, sysroot-hello and sysroot-triangle klogs).

## Every orbsdk build uses it

Since ORB-38, the smoke test (`--sysroot`), the examples, the kit runtime, Mesa and OpenGothic all build on the sysroot:

- `tests/kit-runtime` builds with `cmake/orbsdk.cmake` and installs `liborbis-runtime.a` into `usr/lib`. `build-sysroot.sh` carries it across a rebuild.
- `tests/mesa` generates its own meson cross file from the sysroot and no longer reads the kit's `orbis.ini.in`.
- `tests/opengothic` builds with `cmake/orbsdk.cmake`.

`cmake/orbsdk-runtimes.cmake`, which wrapped the kit's toolchain file and rewrote its flag strings, is deleted. The build order is: `scripts/build-runtimes.sh`, then `scripts/build-sysroot.sh`, then `tests/kit-runtime/build.sh`, then everything else.

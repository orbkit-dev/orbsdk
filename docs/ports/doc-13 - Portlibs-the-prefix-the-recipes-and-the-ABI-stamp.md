---
id: doc-13
title: 'Portlibs: the prefix, the recipes and the ABI stamp'
type: guide
created_date: '2026-09-21 17:31'
updated_date: '2026-09-23 11:34'
---
ORB-46, decision-17. How portlibs are built, installed and checked. The recipes and `orbis-portlib` came from orbis-porting-kit at 88508eb (`portlibs/`, `scripts/orbis-portlib.sh`, `PORTLIBS.md`); the kit only checked a prefix, orbsdk also builds it.

## The prefix

`build/portlibs` (`ORBSDK_PORTLIBS`), with `lib/`, `include/`, `lib/cmake/<Pkg>/`, `lib/pkgconfig/`, `share/licenses/<name>/` and `share/orbsdk/portlibs/<name>.abi`. `cmake/orbsdk.cmake`:

- adds it to `CMAKE_FIND_ROOT_PATH` after the sysroot, and to `CMAKE_PREFIX_PATH`, so `find_package(SDL2)` or `find_package(OrbisMesa)` finds it;
- sets `PKG_CONFIG_LIBDIR` to its `lib/pkgconfig` and the sysroot's, with no `PKG_CONFIG_SYSROOT_DIR`: every `.pc` here is relocatable (`prefix=${pcfiledir}/../..`), and a sysroot prefix would be prepended to an already absolute path;
- makes it the default `CMAKE_INSTALL_PREFIX`, so `cmake --install` without `--prefix` lands there.

⚠ **`find_package` or `pkg-config` is the only route into the prefix, so nothing else may answer the
same question.** The prefix reaches a compile as an `-I` and a `-L`; the sysroot is on the default
search path because of `--sysroot`. Until ORB-74 the sysroot also carried the SDK's SDL 2.0.9 headers
and `libSDL2.a` beside this prefix's 2.32.10, so a bare `#include <SDL2/SDL.h>` and `-lSDL2` silently
used the older pair. `tools/orbis-portlib.sh check --all` now fails on any path the two trees share —
a header by path, an archive by its `-l` name. See decision-26 and doc-10.

## The ABI stamp

`scripts/finish-sysroot.sh` hashes every header in `usr/include` by path and content, writes the first 16 hex digits to `.orbsdk-abi`. `orbis-portlib build` writes that value to `share/orbsdk/portlibs/<name>.abi` after a successful install. `cmake/orbsdk.cmake` compares every stamp in the prefix with the sysroot's and stops the configure, naming the stale portlibs and `tools/orbis-portlib.sh build --all`. The check is skipped in `try_compile` and while `orbis-portlib build` runs (`ORBSDK_PORTLIBS_UNCHECKED`, variable or environment), because a rebuild configures on a sysroot its old stamp disagrees with.

Why headers only: a static portlib's objects depend on the layouts and constants they were compiled with, not on the sysroot's archives, which are linked into the final program. Why every header: a comment change is a false alarm that costs a rebuild; a missed layout change is decision-16's two-layouts-in-one-program failure, which links cleanly and fails on the console.

`tests/pins/check.sh` asks each remote whether the commit that a recipe, `scripts/build-pkgtool.sh` or a lock file pins is on the branch it names. It needs the network. Run it before a merge that moves a pin.

`tests/portlibs/check.sh` checks the real prefix and runs the negative control on a scratch prefix: a current stamp configures, `0000000000000000` does not, and the failure is the stamp's.

## Recipes

`ports/libraries/<name>.recipe`: `key: value`, `#` starts a comment, a repeated key is a list (the `SERIES` format of doc-14).

| key | meaning |
|---|---|
| `upstream:`, `ref:` | where the source comes from: upstream's URL, not our fork's |
| `fork:`, `pin:` | our tree and its base; the commit the recipe was written against |
| `patches:` | `none`, `fork` with the reason, or a wrap/registry reference |
| `upstream-sha256:`, `patches-url:`, `patches-sha256:` | for a source or wrap fetched rather than cloned: what is downloaded and what it must hash to |
| `source:` | the checkout, as an `env.sh` variable |
| `build-dir:` | the out-of-tree build directory, wiped by `scripts/stale-build.sh` when the sysroot's ABI stamp moves (doc-10) |
| `depends:` | portlibs to build first |
| `depends-orbis:`, `depends-prospero:` | the same, for one console |
| `targets:` | the consoles it is built for; without the line, both |
| `build:` | shell lines, run in order with `set -euo pipefail` and the `ORBSDK_*` paths exported |
| `built-by:` | another recipe's build installs this one (zlib, by orbis-mesa) |
| `version:`, `version-from:` | what the prefix must report, and the `.pc` it is read from |
| `find-package:`, `resolves:` | the package a consumer names, and path variables that must resolve inside the prefix |
| `provides:` | every file in the prefix the recipe owns; a glob is allowed |

`upstream:` and `fork:` are both kept because at an update the question is where the source comes from, and "our copy" does not answer it. `pin:` is what the recipe was written against, not what the prefix was built from; `check` reports a moved checkout as a note, not a failure.

## orbis-portlib

- `build <name>|--all`: builds `depends:` first and the owner of a `built-by:`; removes the stamp, runs the `build:` lines, stamps the recipe and everything it builds, then runs `check`.
- `check <name>|--all`: every `provides:` is present; `version:` matches `version-from:`; the stamp exists and equals the sysroot's; `find_package(<find-package> CONFIG REQUIRED)` configures with `cmake/orbsdk.cmake` and every `resolves:` variable is set and inside the prefix. `--all` also notes archives and `.pc` files no recipe claims.
- `list`, `show <name>`.

⚠ **The resolve check configures a consumer rather than grepping config files**, because of the 2026-09-20 outage: a Mesa install wrote `set_and_check(OrbisMesa_INCLUDE_DIR "/usr/local/include")` while its files landed in the prefix, since `include(GNUInstallDirs)` ran before the prefix was forced. Every file check passed. On a host where `/usr/local/include` exists, `set_and_check` passes too, and a cross build gets the host's headers.

## The three portlibs

- **orbis-mesa**: `ports/libraries/orbis-mesa.sh` runs meson in `$ORBSDK_MESA_BUILD` with mesa-ps's own options and a cross file generated from the sysroot (the same compile and link line as `cmake/orbsdk.cmake`). ⚠ A changed cross file wipes the meson build, because `--reconfigure` keeps the old link arguments. It then runs mesa-ps's `build-support/orbis/portlib`, a CMake project that compiles nothing and installs the archives, Mesa's own EGL, GLES and Vulkan headers (the SDK's `include/` has PIGLET's, a different GL stack), and the `OrbisMesa` and `ZLIB` packages. `OrbisMesa::GL` and `OrbisMesa::Vulkan` add `--allow-multiple-definition`; `runtime/vkloader` uses the package's variables instead and links RADV `--whole-archive` without it. The PlayStation 5 gets the same recipe and the same options: `ORBSDK_TARGET` chooses the cross file, the build directory and the prefix. What a program links for the GPU differs, `libSceAgc` and `libSceAgcDriver` in place of `libSceGnmDriver`; the package and `vkloader` name them. Mesa has C11 thread functions of its own, with other values of `thrd_success` than the SDK's `<threads.h>`, and compares results with 0 in places, so it cannot use the SDK's. As archives its functions have link names with the prefix `mesa_` (`src/c11/threads_own_names.h`). Before that a program that linked the driver got Mesa's `mtx_init` and `tss_create` and took success for an error: OpenGothic had no music, and OpenAL Soft threw at start (orb-misc.12).
- **zlib**: Mesa's meson wrap (zlib 1.3.1 with wrapdb's `meson.build`, which installs the checked-in `zconf.h`). One `lib/libz.a`, installed once by the Mesa package and named by both `OrbisMesa` and `ZLIB`.
- **sdl2**: `SDL2/orbis`, the `orbis-2.32` fork's CMake project (2.32.10), with the audio (sceAudioOut), joystick (libScePad) and EGL video backends. It finds Mesa's EGL headers through `find_package(OrbisMesa)` in the prefix. On the PlayStation 5 the video backend draws with the CPU and needs no Mesa (doc-35).

- **openal-soft**: OpenAL Soft from upstream's archive, a static library that plays through SDL2. A CMake program calls
  `find_package(SDL2)` before `find_package(OpenAL CONFIG)`. OpenMW and RBDOOM-3-BFG use it.

## A program's own libraries

A library that one program uses is not a portlib. The program's script builds it into another prefix and gives that prefix to
the toolchain file in `ORBSDK_EXTRA_PREFIXES`, a list. CMake and pkg-config then look there after the portlibs.
`ports/openmw/libraries.sh` is the example (doc-51).

## Not here

No binary packages and no package server (decision-14). A portlib installed by hand has no stamp and fails `check`.

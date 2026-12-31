<p align="center">
  <img src="assets/orbkit-256.png" width="128" height="128" alt="OrbKit">
</p>

<h1 align="center">orbsdk</h1>

<p align="center">
  An open source SDK for PlayStation 4 and PlayStation 5 homebrew, built from source:<br>
  stock clang, a FreeBSD C library, a current libc++, and Vulkan and OpenGL ES through Mesa.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.1.0-blue" alt="Version 0.1.0">
  <img src="https://img.shields.io/badge/target-PlayStation%204%20%7C%205-003791" alt="Targets: PlayStation 4 and 5">
  <img src="https://img.shields.io/badge/LLVM-22.1.8-262D3A" alt="LLVM 22.1.8">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-BSD--2--Clause-blue" alt="Licence: BSD-2-Clause"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#using-it-in-a-project">Using it</a> ·
  <a href="#building-the-sdk">Building the SDK</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="#status">Status</a>
</p>

---

Both consoles run a kernel derived from FreeBSD. orbsdk treats them as what that makes them: two more
FreeBSD targets for clang. You compile ordinary C and C++ with `orbis-clang` or CMake, and get a package
that installs on a console able to run homebrew. `ORBSDK_TARGET=prospero` chooses the PlayStation 5.

## Features

- **A current toolchain.** Unmodified LLVM 22.1.8, with libc++, libc++abi and libunwind built from the same
  release.
- **A real C library.** FreeBSD 11's libc and libm on top of the console's own libkernel, with FreeBSD's
  headers.
- **Graphics.** Vulkan (RADV) and OpenGL ES through a [Mesa port](https://github.com/orbkit-dev/mesa-ps),
  and SDL2 on top of it.
- **From source to package.** `orbis_create_app()` in CMake links, converts and packages your program.
- **An ABI that is measured.** Structure layouts are read off a console and checked by the compiler in
  [`abi/orbis_abi.h`](abi/orbis_abi.h), so a wrong header fails the build and not your program.
- **One reproducible archive.** The same inputs give the same SDK, byte for byte.

These run on hardware with it: [OpenGothic](ports/opengothic),
[Sonic 3 A.I.R.](https://github.com/orbis-ports/sonic3air) and
[RetroArch](https://github.com/orbis-ports/RetroArch) with libretro cores.

## Quick start

There is no binary release yet, so [build the SDK](#building-the-sdk) first. Then create a project:

```sh
tools/orbis-new.sh mygame          # C; --type cpp, vulkan or sdl2 for the others
cd mygame
./build.sh ps4                     # or ps5; what the console installs is under build/
```

`tools/orbis-new.sh --check` lists anything missing on your machine and how to get it.

The program is ordinary C:

```c
#include <stdio.h>

int main(void)
{
    printf("mygame: alive\n");     /* stdout goes to the console's kernel log */
    return 0;
}
```

To run it, send the package to a console with an FTP server on port 2121, install it there and start it:

```sh
export ORBIS_CONSOLE=<the console's address>
./build.sh ps4 --deploy                   # uploads to /data/pkg, for the PS5 to /data/homebrew
<orbsdk>/tools/logs.sh klog               # shows the program's output
```

> [!NOTE]
> A program that returns 0 from `main` ends without a crash report. Another status leaves one with `SIGSYS`.
> [Working with the console](docs/console/doc-4%20-%20Working-with-the-console-deploy-logs-and-reading-klog.md)
> explains how to read the log.

## Using it in a project

**CMake.** Two calls turn an executable into a package, or into a PlayStation 5 title's folder:

```cmake
add_executable(mygame main.c)

orbsdk_verify()
orbis_create_app(mygame TITLE_ID TMPS12144 TITLE "mygame")
```

```sh
<orbsdk>/build/bin/orbis-cmake -S . -B build -G Ninja
cmake --build build
```

**Other build systems.** The compiler carries every flag in its own configuration file, so naming it is
enough:

```sh
make CC=<orbsdk>/build/bin/orbis-clang CXX=<orbsdk>/build/bin/orbis-clang++
```

`orbis-pkg-config` finds the ported libraries, and `orbis.ini` is a Meson cross file. Code for the console
goes under `#ifdef __ORBIS__`.

[`examples/hello`](examples/hello) is a small complete program, and [`examples/triangle`](examples/triangle)
draws with Vulkan.

## Building the SDK

**You need** macOS on ARM64, git, CMake, Ninja, Meson, Python 3, pkg-config, lftp, and
[Nix](https://nixos.org/download), which supplies what Mesa's build and the packager need. The Vulkan example
needs glslang, and an SDK archive zstd. The pinned LLVM and FreeBSD sources take about 11 GB. The scripts also
know Linux on x86-64 and ARM64, but orbsdk has not been tested there.

**You also need**, for now, an unpacked [OpenOrbis toolchain](https://github.com/OpenOrbis/OpenOrbis-PS4-Toolchain)
v0.5.4 in `~/.local/opt/openorbis`, or wherever `OO_PS4_TOOLCHAIN` points. The PlayStation 4's declarations
of Sony's API still come from it. They are being replaced by [orbabi](https://github.com/orbkit-dev/orbabi).

```sh
git clone https://github.com/orbkit-dev/orbsdk.git
git clone https://github.com/orbkit-dev/mesa-ps.git
git clone https://github.com/orbkit-dev/SDL2.git
git clone https://github.com/orbis-ports/LibOrbisPkg.git
cd orbsdk

scripts/fetch-llvm.sh
scripts/fetch-freebsd.sh
scripts/fetch-orbabi.sh            # the PlayStation 5's declarations, and a check of the names

scripts/build-sdk.sh               # headers, compiler driver, C library, C++ runtime
scripts/build-pkgtool.sh           # the packager
tools/orbis-portlib.sh build --all # Mesa, SDL2, zlib, FreeType
```

Put `ORBSDK_TARGET=prospero` before `build-sdk.sh` and `orbis-portlib.sh` to build for the PlayStation 5.

The packager, Mesa and SDL2 are built from forks, each checked out beside this repository on its default
branch. [`scripts/env.sh`](scripts/env.sh) lists where each is expected and the variable that moves it.

| Fork | Of | Why |
|---|---|---|
| [mesa-ps](https://github.com/orbkit-dev/mesa-ps) | [Mesa](https://gitlab.freedesktop.org/mesa/mesa) | the console's GPU interface; a permanent fork ([decision-13](docs/decisions/decision-13%20-%20Mesa-stays-a-permanent-fork.md)) |
| [SDL2](https://github.com/orbkit-dev/SDL2) | [SDL](https://github.com/libsdl-org/SDL) 2.32.10 | video, audio and input for the console |
| [LibOrbisPkg](https://github.com/orbis-ports/LibOrbisPkg) | [LibOrbisPkg](https://github.com/maxton/LibOrbisPkg) 0.2 | two lines, to build with .NET 10 |

`scripts/package-sdk.sh` then writes the whole SDK as one archive to `build/dist/`. Unpack it anywhere and
run its `install.sh`.

## Repository layout

| Path | Contents |
|---|---|
| [`toolchain/`](toolchain), [`cmake/`](cmake) | the compiler driver, the CMake toolchain file and its functions |
| [`sysroot/`](sysroot) | orbsdk's own headers, the linker script and the patches on FreeBSD's headers |
| [`runtime/`](runtime) | startup code, the C library's build, and `liborbis`: JIT memory, logging, text input |
| [`abi/`](abi) | what was measured on the console, as compile-time checks, with the logs |
| [`nids/`](nids) | the names and identifiers of the console's system functions |
| [`ports/`](ports) | recipes for the ported libraries, and what a ported program needs |
| [`tools/`](tools) | post-link conversion, packaging, deployment, logs, project creation |
| [`examples/`](examples), [`tests/`](tests) | example programs, and the checks; `tests/run.sh` runs those that need no console |

## Documentation

| To | Read |
|---|---|
| deploy to a console and read its log | [Working with the console](docs/console/doc-4%20-%20Working-with-the-console-deploy-logs-and-reading-klog.md) |
| package a program and use the CMake functions | [Packaging and the program API](docs/toolchain/doc-12%20-%20Packaging-deploy-and-the-program-API.md) |
| build a loadable module | [Loadable modules](docs/toolchain/doc-15%20-%20Loadable-modules-.prx.md) |
| add or build a library | [Portlibs](docs/ports/doc-13%20-%20Portlibs-the-prefix-the-recipes-and-the-ABI-stamp.md) |
| see what is known about the platform's ABI | [`abi/ABI.md`](abi/ABI.md) for the PS4, [`abi/prospero_abi.h`](abi/prospero_abi.h) for the PS5 |
| know why something is the way it is | [the decisions](docs/decisions) |
| see where the project is going | [the plan](plan.md) |

## Status

Version 0.1.0, in active development. Interfaces still change between versions. Everything is developed and
tested on one PlayStation 4 on firmware 11.00 and one PlayStation 5 on firmware 13.60.

| | |
|---|---|
| ✅ Works on both | C and C++ programs, threads, exceptions, `std::filesystem`, SDL2, Vulkan, OpenGL ES, OpenGothic |
| ✅ Works on the PlayStation 4 | loadable modules, packages, RetroArch |
| 🚧 In progress | replacing the last OpenOrbis headers, a larger catalogue of libraries, binary releases |

## Related projects

| Repository | Role |
|---|---|
| [orbabi](https://github.com/orbkit-dev/orbabi) | generated headers and manual pages for the system API of both consoles |
| [orbdata](https://github.com/orbkit-dev/orbdata) | the measurements and names behind orbabi |
| [orbatlas](https://github.com/orbkit-dev/orbatlas) | the tool that measures and generates them |
| [orbis-ports](https://github.com/orbis-ports) | the games and libraries ported with orbsdk |

## Contributing

Bug reports and ports are welcome. A useful report names the orbsdk commit and the console's firmware, and
includes the kernel log. Please remove identifiers such as account names from the log first.

[CLAUDE.md](CLAUDE.md) holds the working rules, for people and coding agents alike. Two matter most:

- **Never include Sony's files**, or code copied from Sony or from projects with an incompatible licence.
- **Measure, do not assume.** A fact about the console comes with the log or test that shows it.

Forks and repackaging are welcome too.

## Licence

orbsdk is released under [BSD-2-Clause](LICENSE). Some files are under [MIT](LICENSE.MIT), and say so in their header.

A built SDK also holds other projects' work under their own terms: FreeBSD, LLVM, Mesa, SDL2 and others. For
the PlayStation 4 it currently includes 28 headers from OpenOrbis, which are GPL-3.0. The generated
`sysroot/NOTICE.md` lists the origin and licence of every part of the sysroot.

orbsdk is not affiliated with or endorsed by Sony. It contains no Sony code. "PlayStation" is a trademark of
Sony Interactive Entertainment Inc.

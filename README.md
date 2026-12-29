<p align="center">
  <img src="assets/orbkit-256.png" width="128" height="128" alt="OrbKit">
</p>

<h1 align="center">orbsdk</h1>

<p align="center">
  An open source SDK for PlayStation 4 homebrew, built from source:<br>
  stock clang, a FreeBSD C library, a current libc++, and Vulkan and OpenGL ES through Mesa.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.1.0-blue" alt="Version 0.1.0">
  <img src="https://img.shields.io/badge/target-PlayStation%204-003791" alt="Target: PlayStation 4">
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

The PlayStation 4 runs a kernel derived from FreeBSD. orbsdk treats it as what that makes it: one more
FreeBSD target for clang. You compile ordinary C and C++ with `orbis-clang` or CMake, and get a package
that installs on a console able to run homebrew.

## Features

- **A current toolchain.** Unmodified LLVM 22.1.8, with libc++, libc++abi and libunwind built from the same
  release.
- **A real C library.** FreeBSD 11's libc and libm on top of the console's own libkernel, with FreeBSD's
  headers.
- **Graphics.** Vulkan (RADV) and OpenGL ES through a [Mesa port](https://github.com/orbis-ports/mesa-ps4),
  and SDL2 on top of it.
- **From source to package.** `orbis_create_pkg()` in CMake links, converts and packages your program.
- **An ABI that is measured.** Structure layouts are read off a console and checked by the compiler in
  [`abi/orbis_abi.h`](abi/orbis_abi.h), so a wrong header fails the build and not your program.
- **One reproducible archive.** The same inputs give the same SDK, byte for byte.

These run on hardware with it: [OpenGothic](https://github.com/orbis-ports/OpenGothic),
[Sonic 3 A.I.R.](https://github.com/orbis-ports/sonic3air) and
[RetroArch](https://github.com/orbis-ports/RetroArch) with libretro cores.

## Quick start

There is no binary release yet, so [build the SDK](#building-the-sdk) first. Then create a project:

```sh
tools/orbis-new.sh mygame          # C; --type cpp or --type vulkan for the others
cd mygame
./build.sh                         # writes the .pkg under build/
```

`tools/orbis-new.sh --check` lists anything missing on your machine and how to get it.

The program is ordinary C:

```c
#include <stdio.h>
#include <unistd.h>

int main(void)
{
    printf("mygame: alive\n");     /* stdout goes to the console's kernel log */
    fflush(stdout);
    for (;;)
        sleep(1);
}
```

To run it, send the package to a console with an FTP server on port 2121, install it there and start it:

```sh
export ORBIS_CONSOLE=<the console's address>
./build.sh --deploy                       # uploads to /data/pkg
<orbsdk>/tools/logs.sh klog               # shows the program's output
```

> [!NOTE]
> Returning from `main` ends in a `SIGSYS` crash report. On this console that is a normal exit.
> [Working with the console](docs/console/doc-4%20-%20Working-with-the-console-deploy-logs-and-reading-klog.md)
> explains how to read the log.

## Using it in a project

**CMake.** Three calls turn an executable into a package:

```cmake
add_executable(mygame main.c)

orbsdk_verify()
orbis_create_eboot(mygame)
orbis_create_pkg(mygame TITLE_ID TMPS12144 TITLE "mygame")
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

**You need** macOS on ARM64, CMake, Ninja, Meson, Python 3, lftp, and .NET 10 or
[Nix](https://nixos.org/download), which supplies it. The pinned LLVM and FreeBSD sources take about 11 GB.
The scripts also know Linux on x86-64 and ARM64, but orbsdk has not been tested there.

**You also need**, for now, an unpacked [OpenOrbis toolchain](https://github.com/OpenOrbis/OpenOrbis-PS4-Toolchain)
v0.5.4 in `~/.local/opt/openorbis`, or wherever `OO_PS4_TOOLCHAIN` points. The declarations of Sony's API
still come from it. They are being replaced by [orbabi](https://github.com/orbkit-dev/orbabi).

```sh
scripts/fetch-llvm.sh
scripts/fetch-freebsd.sh
scripts/fetch-orbabi.sh            # only for the PlayStation 5

scripts/build-sysroot.sh           # headers, startup code, compiler driver
scripts/build-libc.sh              # the C library
scripts/build-runtimes.sh          # the C++ runtime
scripts/build-sysroot.sh           # again, now with the libraries

scripts/build-pkgtool.sh           # the packager
tools/orbis-portlib.sh build --all # Mesa, SDL2, zlib, FreeType
```

The sysroot script runs twice because the libraries are compiled against the headers it installs.

The packager, Mesa and SDL2 are built from forks, each checked out beside this repository on its `orbsdk`
branch. [`scripts/env.sh`](scripts/env.sh) lists where each is expected and the variable that moves it.

| Fork | Of | Why |
|---|---|---|
| [mesa-ps4](https://github.com/orbis-ports/mesa-ps4) | [Mesa](https://gitlab.freedesktop.org/mesa/mesa) | the console's GPU interface; a permanent fork ([decision-13](docs/decisions/decision-13%20-%20Mesa-stays-a-permanent-fork.md)) |
| [SDL2](https://github.com/orbis-ports/SDL2) | [SDL](https://github.com/libsdl-org/SDL) 2.32.10 | video, audio and input for the console |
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
| [`ports/`](ports) | recipes for the ported libraries |
| [`tools/`](tools) | post-link conversion, packaging, deployment, logs, project creation |
| [`examples/`](examples), [`tests/`](tests) | example programs, and the checks |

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
tested on one PlayStation 4, on firmware 11.00.

| | |
|---|---|
| ✅ Works | C and C++ programs, threads, exceptions, `std::filesystem`, loadable modules, Vulkan, OpenGL ES, SDL2 |
| 🚧 In progress | replacing the last OpenOrbis headers, a larger catalogue of libraries, binary releases |
| 📋 Planned | PlayStation 5 as a second target ([plan](plan.md#9-playstation-5-prospero--accepted-2026-12-29)). A first test program runs there; no port does yet |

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

orbsdk is released under [BSD-2-Clause](LICENSE). Some files are under MIT, and say so in their header.

A built SDK also holds other projects' work under their own terms: FreeBSD, LLVM, Mesa, SDL2 and others. It
currently includes 28 headers from OpenOrbis, which are GPL-3.0. The generated `sysroot/NOTICE.md` lists the
origin and licence of every part of the sysroot.

orbsdk is not affiliated with or endorsed by Sony. It contains no Sony code. "PlayStation" is a trademark of
Sony Interactive Entertainment Inc.

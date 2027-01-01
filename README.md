<p align="center">
  <img src="assets/orbkit-256.png" width="128" height="128" alt="OrbKit">
</p>

<h1 align="center">orbsdk</h1>

<p align="center">
  An open source SDK for PlayStation 4 and PlayStation 5 homebrew, built from source:<br>
  stock clang, a FreeBSD C library, a current libc++, and Vulkan and OpenGL ES through Mesa.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.0.0--rc1-blue" alt="Version 1.0.0-rc1">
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

[`ports/`](ports) has what these programs need to build for both consoles: OpenGothic, Sonic 3 A.I.R., OpenMW, RBDOOM-3-BFG, vkQuake,
fheroes2, Augustus and OpenTyrian, and RetroArch with its cores for the PlayStation 4. You supply the data of the games.

## Quick start

Install the newest release on macOS (Apple silicon) or Linux (x86-64, ARM64):

```sh
curl -fsSL https://raw.githubusercontent.com/orbkit-dev/orbsdk/main/get.sh | bash
```

It installs to `~/.orbsdk` and adds the SDK to your `PATH`; [`get.sh`](get.sh) lists its options. Of LLVM, which it downloads from
the LLVM project, it keeps about 0.6 to 0.9 GB. Then open a new terminal and create a project:

```sh
orbis-new mygame                   # C; --type cpp, vulkan or sdl2 for the others
cd mygame
./build.sh ps4                     # or ps5; what the console installs is under build/
```

`orbis-new --check` lists anything missing on your machine and how to get it.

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
~/.orbsdk/current/share/orbsdk/tools/logs.sh klog   # shows the program's output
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
orbis-cmake -S . -B build -G Ninja         # prospero-cmake for the PlayStation 5
cmake --build build
```

**Other build systems.** The compiler carries every flag in its own configuration file, so naming it is
enough:

```sh
make CC=orbis-clang CXX=orbis-clang++
```

`orbis-pkg-config` finds the ported libraries, and `orbis.ini` is a Meson cross file. Code for the console
goes under `#ifdef __ORBIS__`.

[`examples/hello`](examples/hello) is a small complete program, and [`examples/triangle`](examples/triangle)
draws with Vulkan.

**GitHub Actions.** The setup action installs the SDK and puts it on `PATH`
([more](docs/toolchain/doc-55%20-%20Building-the-SDK-on-a-server-releases-the-installer-and-the-setup-action.md)):

```yaml
- uses: orbkit-dev/orbsdk@main
```

## Building the SDK

**You need** macOS on ARM64, or Linux on x86-64 or ARM64, with git, CMake, Ninja, Meson, Python 3, pkg-config,
lftp, and [Nix](https://nixos.org/download), which supplies what Mesa's build needs. The Vulkan example needs
glslang, and an SDK archive zstd. The pinned LLVM and FreeBSD sources take about 2 GB, and
as much again for what was downloaded.
[`ci/linux/Dockerfile`](ci/linux/Dockerfile) is a Linux system with all of it.

```sh
git clone https://github.com/orbkit-dev/orbsdk.git
git clone https://github.com/orbkit-dev/mesa-ps.git
git clone https://github.com/orbkit-dev/SDL2.git
git clone https://github.com/orbis-ports/LibOrbisPkg.git
cd orbsdk

scripts/fetch-llvm.sh
scripts/fetch-freebsd.sh
scripts/fetch-orbabi.sh            # the declarations of Sony's API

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

Version 1.0.0-rc1, a release candidate for developers and for testing. Interfaces still change between versions. Everything is developed and
tested on one PlayStation 4 on firmware 11.00 and one PlayStation 5 on firmware 13.60.

| | |
|---|---|
| ✅ Works on both | C and C++ programs, threads, exceptions, `std::filesystem`, SDL2, Vulkan, OpenGL ES, OpenGothic |
| ✅ Works on the PlayStation 4 | loadable modules, packages, RetroArch |
| 🚧 In progress | RetroArch on the PlayStation 5, a larger catalogue of libraries |

## Related projects

| Repository | Role |
|---|---|
| [orbabi](https://github.com/orbkit-dev/orbabi) | generated headers and manual pages for the system API of both consoles |
| [orbdata](https://github.com/orbkit-dev/orbdata) | the measurements and names behind orbabi |
| [orbatlas](https://github.com/orbkit-dev/orbatlas) | the tool that measures and generates them |
| [orbis-ports](https://github.com/orbis-ports) | the games and libraries ported with orbsdk |

## Contributing

Bug reports, results from other consoles and small fixes are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) says how. Two rules matter most:

- **Never include Sony's files**, or code copied from Sony or from projects with an incompatible licence.
- **Measure, do not assume.** A fact about the console comes with the log or test that shows it.

Forks and repackaging are welcome too.

## Licence

orbsdk is released under [BSD-2-Clause](LICENSE). Some files are under [MIT](LICENSE.MIT), and say so in their header.

A built SDK also holds other projects' work under their own terms: FreeBSD, LLVM, Mesa, SDL2 and others. The
generated `sysroot/NOTICE.md` lists the origin and licence of every part of the sysroot.

orbsdk is not affiliated with or endorsed by Sony. It contains no Sony code. "PlayStation" is a trademark of
Sony Interactive Entertainment Inc.

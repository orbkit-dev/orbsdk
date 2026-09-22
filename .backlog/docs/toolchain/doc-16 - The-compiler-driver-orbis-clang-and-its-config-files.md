---
id: doc-16
title: 'The compiler driver: orbis-clang and its config files'
type: guide
created_date: '2026-09-22 10:52'
---


ORB-13, decision-5. The target's compile and link flags are in clang config files, and every build
system reaches them by calling `orbis-clang`.

## What is in `<root>/bin`

`scripts/build-sysroot.sh` assembles it next to the sysroot. Everything in it is relative to `bin/`,
so the root can move.

| file | what |
|---|---|
| `orbis-clang`, `orbis-clang++` | `llvm/bin/clang --config=<the config>`. With `-shared` the link is a loadable module (.prx), and `-shared` is removed |
| `orbis-common.cfg` | target, `--sysroot=<CFGDIR>/../sysroot`, the four platform macros, `-fPIC -funwind-tables`, and the driver options `-nostdlib -fuse-ld=lld -pie` |
| `orbis-exe.cfg` | `@orbis-common.cfg`; the corrections and libc16 objects as `-Wl,` options, so they come before the program's objects; the rest of the link as `$`-options |
| `orbis-module.cfg` | `@orbis-common.cfg` plus orbsdk-module.pc's link, all as `$`-options |
| `orbis-exe++.cfg`, `orbis-module++.cfg` | the same plus `-include orbis_prefix.h` |
| `orbis-pkg-config` | pkg-config on the portlibs prefix and the sysroot only; `PKG_CONFIG_PATH` is cleared |
| `orbis-cmake` | cmake with `share/orbsdk/cmake/orbsdk.cmake`; `--build`, `--install` pass through |
| `orbis-ar`, `orbis-ranlib`, `orbis-strip`, `orbis-nm`, `orbis-objcopy` | the pinned LLVM's tools, under names autotools and meson look for |
| `orbis.ini` | the meson cross file: programs only, `@DIRNAME@`-relative |
| `llvm` | a link to the pinned LLVM (ORB-37 moves it inside the root) |

Use:

    make CC=orbis-clang
    ./configure --host=x86_64-unknown-freebsd11 CC=orbis-clang AR=orbis-ar RANLIB=orbis-ranlib
    orbis-cmake -G Ninja -S . -B build
    meson setup build --cross-file <root>/bin/orbis.ini

The CMake system is `Orbis`: `cmake/Platform/Orbis.cmake` is Generic (no shared libraries, neither
`UNIX` nor `WIN32`) plus `orbsdk_verify`, `orbis_create_eboot` and `orbis_create_pkg`.

## Three things the design had to meet

**The wrapper passes `--config`, rather than clang loading a config by its own name.** A clang named
`<triple>-clang` loads `<triple>.cfg` beside it, but the file it finds depends on how the executable
path resolves through links, and the wrapper also has to choose between the executable and the module
link. Passing the file is explicit and costs one `exec`.

**A `$`-option cannot carry a driver option.** `$-nostdlib`, `$-fuse-ld=lld` and `$-pie` in the tail
are ignored by the driver, which then adds FreeBSD's crt objects and calls the host `ld`. They are in
`orbis-common.cfg` instead. The driver claims config-file options, so at `-c` they cause no
unused-argument warning.

**The corrections come before the program's objects.** A `$`-option goes after every input, but
an executable needs the whole-archive corrections and the libc16 objects first, as the CMake toolchain
file always linked them: `.init_array` runs in link order, and `orbis_paths.o` has a dynamic
initialiser (`std::string s_rootOverride`) that must run before a program's constructors can call it.
So they are in the leading part of the config as `-Wl,` options, which a compile does not treat as
inputs. `orbsdk.pc` links them after the objects; RetroArch, the one consumer of that order, moves to
the config in ORB-15.

Measured 2026-09-22: deqp-vk built with `orbis-clang` is byte-identical to a clean build with the
previous toolchain file. OpenGothic's objects are identical apart from its build stamp, and its link
is identical to the old CMake link of the same objects. Mesa, SDL2 and zlib, rebuilt from scratch
through the cross file and the toolchain file, give the same archives.

## A build directory from before

CMake keeps the compiler it detected first. A build directory configured with the bare clang goes on
compiling with it, and with none of the flags. `cmake/orbsdk.cmake` stops with an error when a
detected compiler is not `orbis-clang`. The test scripts under `tests/` remove such a cache
themselves.

The same effect had already hidden a change: OpenGothic's, sonic3air's and the CTS's caches predated
ORB-45, so their links left out `libc16_fnmatch.o` until they were reconfigured.

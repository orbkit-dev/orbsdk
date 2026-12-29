---
id: doc-16
title: 'The compiler driver: orbis-clang and its config files'
type: guide
created_date: '2026-09-22 10:52'
updated_date: '2026-09-23 09:49'
---
ORB-13, decision-5. The target's compile and link flags are in clang config files, and every build
system reaches them by calling `orbis-clang`.

## What is in `<root>/bin`

`scripts/build-sysroot.sh` assembles it next to the sysroot. Everything in it is relative to `bin/`,
so the root can move.

| file | what |
|---|---|
| `orbis-clang`, `orbis-clang++` | `llvm/bin/clang --config=<the config>`. `-shared` **selects** `orbis-module.cfg` and is removed from the argv; `orbis-module.cfg` supplies it again to lld (see the ⚠ below) |
| `orbis-common.cfg` | target, `--sysroot=<CFGDIR>/../sysroot`, the four platform macros, `-fPIC -funwind-tables`, `-fuse-init-array`, and the driver options `-nostdlib -fuse-ld=lld`. **Since ORB-62 it carries no link-kind flag at all** |
| `orbis-exe.cfg` | `@orbis-common.cfg`, then `-pie`; then the rest of the link as `$`-options — the script, the page size, `-z nodynamic-undefined-weak`, one `$-Wl,-u,<name>` per override, the archives, ending at `crt1.o` |
| `orbis-module.cfg` | the same with `-shared`, `$-Wl,-Bsymbolic` and `$-Wl,--no-undefined` (decision-24, ORB-71), ending at `crtlib.o`. It is the same content as `orbsdk-module.pc`; doc-15 has why each of the three flags is there |
| `orbis-exe++.cfg`, `orbis-module++.cfg` | the same plus `-include orbis_prefix.h` |
| `orbis-pkg-config` | pkg-config on the portlibs prefix and the sysroot only; `PKG_CONFIG_PATH` is cleared |
| `orbis-cmake` | cmake with `share/orbsdk/cmake/orbsdk.cmake`; `--build`, `--install` pass through |
| `orbis-elf` | `tools/orbis-elf.py` through `share/orbsdk/tools`, so one wrapper serves a checkout and an installed root (ORB-26) |
| `orbis-create-fself` | the SDK's tool with `OO_PS4_TOOLCHAIN` pointed at the sysroot. ⚠ No build runs it: it survives in a checkout only as the reference side of the byte comparison in `tests/orbis-elf/check.sh`, and `package-sdk.sh` deletes it from the release (doc-18) |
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

**A `$`-option cannot carry a driver option.** `$-nostdlib`, `$-fuse-ld=lld`, `$-pie` and `$-shared` in
the tail are ignored by the driver, which then adds FreeBSD's crt objects and calls the host `ld`. The
ones common to both links are in `orbis-common.cfg`; the link-kind flag is in the per-kind config (see
below). The driver claims config-file options, so at `-c` they cause no unused-argument warning.

⚠ **THE LINK-KIND FLAG MUST NOT LIVE IN `orbis-common.cfg`, AND IT DID UNTIL ORB-62.** Since the
wrapper *consumes* `-shared` in order to choose the config, a `-pie` in the common file meant `-shared`
never reached lld: every `.prx` was linked as a position-independent executable and lld resolved every
thread-local access to local-exec — correctly, because by its own lights it was linking the program. The
symptom was a loaded module's thread-locals landing inside the executable's static TLS block, which is
ORB-62 and decision-24. The repair is that `-pie` belongs to `orbis-exe.cfg` and
`-shared -Bsymbolic --no-undefined` to `orbis-module.cfg`, so a config that selects a link kind is the
only thing that states it.

**The overrides come before the C library, not before the program's objects.** A `$`-option goes after
every input, which is where the archives belong. What matters is that an override in
`liborbis-compat.a` wins over the C library's own member of the same name, and since decision-20 that
is done by naming each one `$-Wl,-u,<name>` — the name enters the undefined set before any archive is
read, and `-lorbis-compat` is ahead of `-lc`. `orbis_paths.o`'s dynamic initialiser
(`std::string s_rootOverride`) still has to run before a program's constructors, which the `-u` on
`open` guarantees by pulling the member in.

## ⚠ No `-D_BSD_SOURCE`, and dropping it in ORB-58 was a behaviour change

FreeBSD gates most of its surface on `__BSD_VISIBLE` and `__POSIX_VISIBLE` and never reads
`_BSD_SOURCE` — but not quite everywhere: `<stdio.h>` reads it to set `_WITH_GETLINE` and
`_WITH_DPRINTF`, and `<unwind.h>` to expose `_Unwind_Backtrace`'s callback types. Measured on this
sysroot (ORB-64): a file calling `getline()` and `dprintf()` compiles with `-D_BSD_SOURCE` and fails
with "call to undeclared function" without it. ORB-60 then measured the cost across the libretro sweep:
**0 of 182 cores fail on `getline`, `dprintf`, `getdelim`, `vdprintf` or `asprintf`.** A port that wants
them asks with `_WITH_GETLINE`/`_WITH_DPRINTF` or `_POSIX_C_SOURCE >= 200809`, which is what FreeBSD
expects and what the macro is not.

## ⚠ A build directory from before

CMake keeps the compiler it detected first. A build directory configured with the bare clang goes on
compiling with it, and with none of the flags. `cmake/orbsdk.cmake` stops with an error when a
detected compiler is not `orbis-clang`. The test scripts under `tests/` remove such a cache themselves.
The same effect had already hidden a change: OpenGothic's, sonic3air's and the CTS's caches predated
ORB-45, so their links left out `libc16_fnmatch.o` until they were reconfigured.

## What this replaced, and the equivalence measurement

Measured 2026-09-22: deqp-vk built with `orbis-clang` is byte-identical to a clean build with the
previous toolchain file. OpenGothic's objects are identical apart from its build stamp, and its link
is identical to the old CMake link of the same objects. Mesa, SDL2 and zlib, rebuilt from scratch
through the cross file and the toolchain file, give the same archives.

⚠ **The leading part of the config file carried `--whole-archive` and a set of loose `libc16_*.o`
objects until 2026-09-23, and both are gone.** `--whole-archive` went with the musl-era link because
against FreeBSD's `libc.a` it defines `abort` beside the libc's own `abort.c.o` and gives a duplicate
symbol rather than an override (decision-20); the `libc16` objects went with the 16-bit `wchar_t` in
ORB-58. RetroArch, once the one consumer of `orbsdk.pc`'s ordering, moved to the config in ORB-15.

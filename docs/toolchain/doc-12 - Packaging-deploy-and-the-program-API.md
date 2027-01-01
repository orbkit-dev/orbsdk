---
id: doc-12
title: 'Packaging, deploy and the program API'
type: guide
created_date: '2026-09-21 17:03'
updated_date: '2026-09-24 16:37'
---
ORB-41. What a program on orbsdk uses to build, package and reach the console, and the facts behind each
tool. The tools came from orbis-porting-kit at 88508eb; their long comments were moved here.

## Layout

| path | what |
|---|---|
| `cmake/orbsdk/package.cmake` | `orbsdk_verify`, `orbis_create_app`, `orbis_create_eboot`; included by `cmake/Platform/Orbis.cmake` (`CMAKE_SYSTEM_NAME Orbis`) |
| `toolchain/` | the compiler driver, `pkg-config`, `cmake`, `elf` and the meson cross file, copied into `<root>/bin` under the console's name with the generated config files (doc-16) |
| `runtime/ps4-app` | the log sink and run-config policy, built by the consumer (ORB-40) |
| `runtime/vkloader` | `ps4-vkloader`, the vk* entry points over RADV |
| `examples/hello`, `examples/triangle` | ORBS00008 and ORBS00009; `tests/examples/build.sh` builds them |
| `tools/make-pkg.sh` | eboot.bin to a .pkg, or to a PlayStation 5 title's folder |
| `tools/deploy.sh` | a .pkg to `/data/pkg`, or a title's folder to `/data/homebrew`, over FTP, verified |
| `tools/logs.sh` | klog over TCP, or `/data/*.log` over FTP |
| `tools/gen-icon0.py` | icon0.png without ImageMagick |
| `tools/orbis-new.sh` | checks the host, then writes a project skeleton |
| `tools/orbis-elf.py` | a linked `.elf` to an `.oelf` and a fake-signed SELF, the `.gp4`, and a dump (ORB-26, doc-22) |
| `tools/orbis-nids.py`, `tools/nids/` | NIDs, the database in `nids/`, the import stubs (ORB-12, doc-18) |

Every tool sources `scripts/env.sh`. Not carried over: `ps4-openorbis.cmake`, `orbis-tls.ld`,
`orbis.ini.in`, `orbis-env.sh` and its path variables (`ORBIS_RUNTIME_DIR`, `ORBIS_PORTLIBS_DIR`,
`ORBIS_WORK`, ...), the `ORBIS_CRT=sdk` option, the release bundle scripts and the CI workflows. Gone
again since: `tools/check-wchar-link.sh`, which failed a link that had extracted a 16-bit `wchar_t`
member of the SDK's `libc.a` — ORB-58 deleted both the members and the check, because FreeBSD's libc is
32-bit throughout and there is nothing left to catch (doc-11). Portlibs, their recipes, `patches/` and
`orbis-patch` are ORB-46 (doc-13, doc-14).

## The CMake API

- `orbsdk_verify()` belongs in the project, after `project()`: it compiles a test program, and while a toolchain file is read there is no compiler to compile it with. It asserts four cheap discriminators with the project's own flags — `sizeof(pthread_mutex_t) == sizeof(void *)` (FreeBSD's thread types are opaque pointers, where musl's were inline structs), `sizeof(mode_t) == 2`, `SIGUSR1 == 30` and `PAGE_SIZE == 16384` — so an `-I` or `-isystem` into another header tree fails the configure (doc-10's layer trap). `abi/orbis_abi.h` holds the full table. It uses C when the project enabled C, otherwise C++.
- `orbis_create_app(<target> TITLE_ID ... TITLE ...)` makes what the console installs, after each build: a `.pkg` for the PlayStation 4, and for the PlayStation 5 the folder `<TITLE_ID>/`, which goes to `/data/homebrew` (doc-29). Nobody writes a `param.sfo` or a `param.json` by hand. `VERSION` is `01.00` unless given. `DATA <directory>` puts a directory into the program under its own name, so `DATA assets` is `/app0/assets`; `EXTRA_FILES <src>:<path>` puts one file at a path. A changed file makes a new package.
- Without `ICON`, `gen-icon0.py` makes one from the title id at configure time. The content label is at most 16 characters. A wrong title id, version or label stops the configure.
- `orbis_create_eboot(<target>)` makes only the `eboot.bin`, with `orbis-elf build`, for a program that packages itself. `orbis_create_app` calls it.
- A program adds `runtime/ps4-app` and `runtime/vkloader` with `add_subdirectory("${ORBSDK_ROOT}/runtime/...")`. `ORBSDK_ROOT` is set by the toolchain file.

## make-pkg

For the PlayStation 5 it writes `sce_sys/param.json` with the fields and values of a title that runs, and puts
`sce_module/libc.prx` beside the `eboot.bin`. Which of the fields the console needs is not measured (doc-29). The rest of
this section is about the PlayStation 4.

`orbis-elf sfo` writes `sce_sys/param.sfo` (`PkgTool.Core sfo_new` and `sfo_setentry` until
ORB-79.3.1, doc-28), `orbis-elf gp4` writes `pkg.gp4` (`create-gp4` until ORB-26), and
`PkgTool.Core pkg_build` makes the package. Unlike `PkgTool.Core`, `orbis-elf sfo` refuses a title of
128 bytes or more instead of writing a `param.sfo` without one. The content id is
`IV0000-<TITLE_ID>_00-<label padded with 0 to 16>`. orbsdk's own `libc.prx` and `libSceFios2.prx` go into
`sce_module/`, built by `runtime/sce-module/build.sh` and staged in the sysroot (ORB-79.4). They were the
OpenOrbis toolchain's until 2026-09-23, and were the last of its binaries inside a shipped package.

⚠ **AND THEY ARE NOT OPTIONAL, THOUGH NOTHING IN THE IMAGE ASKS FOR THEM.** Measured on the console
2026-09-23 (ORB-79.1): a package staged without them dies about a millisecond after `EXEC`, before the
crt prints its first line, with

```
[Sysmodule(837) 959] Loading /app0/sce_module/libSceFios2.prx fails (0x80020002)
[Sysmodule(837) 961] Copy target/sce_module/libSceFios2.prx to /app0/sce_module.
[Sysmodule(837) 720] PRX (libSceFios2) cannot be loaded
exception: 0xa0020102 (PRX_SCE_MODULE_LOAD_ERROR)
```

`0x80020002` is ENOENT. `orbis-elf dump` finds neither name in the `DT_NEEDED` of any image built here,
so the request does not come from us. Four packages, 2026-09-23, settle the shape of it:

| `sce_module/` holds | result |
|---|---|
| nothing | dies on `libSceFios2` |
| `libc.prx` only — the SDK's stub | dies on `libSceFios2` |
| `libc.prx` only — orbsdk's | dies on `libSceFios2` |
| `libSceFios2.prx` only — the SDK's | dies on **`libc`** |
| both, orbsdk's own | runs the whole smoke test |

**So the two requirements are symmetric and unconditional.** ⚠ An earlier version of this document said
the cause was Sony's `libc.sprx` being loaded as a fallback and dragging Fios2 in — `libc.sprx` does
`DT_NEEDED libSceFios2.prx`, uniquely among nine system modules read off the console (rule 5), and that
was a true fact and the wrong cause. **Which component asks for either is not established.** What is
established is that both files must be present, and that a 68 KB module which implements nothing
satisfies the requirement.

⚠ **AND THE MODULE'S OWN CODE IS NOT KNOWN TO RUN.** orbsdk's stubs print a line from `module_start`
through `sceKernelDebugOutText(0, …)` — the same call and channel `runtime/ps4-app` uses to reach klog —
and that line **did not appear** on the run that worked. So the loader is satisfied by a loadable module
of the right name, without calling `module_start`; whether it calls `DT_INIT` was not tested. A
consequence worth stating: nothing here proves the loader then *uses* our module rather than Sony's
internally. It does prove no OpenOrbis binary is in the package.

`make-pkg.sh` fails if either is absent, instead of quietly staging a package that installs and cannot
launch, and `--sce-module <file>` (repeatable) replaces the pair for anyone asking this question again.

A module the program itself loads from `/app0` goes in with `--extra`, which is how g1-smoke ships
`g1mod.prx` and `g1probe.prx`.

- **Where `PkgTool.Core` comes from.** Since ORB-79.3.2, `scripts/build-pkgtool.sh` builds it from orbsdk's LibOrbisPkg fork (`orbis-ports/LibOrbisPkg`, branch `orbsdk`, pinned commit) natively for the host, into `libexec/liborbispkg/`. That fork is upstream v0.2 — the commit the predecessor's bundled binary was built from, byte-identical to it — with its target framework moved from `netcoreapp3.0` to `net10.0`, the first that has arm64 app hosts. A package it writes is byte-identical to one the v0.2 release binary writes from the same `.gp4` and files.
- ⚠ **OpenSSL, historically.** The v0.2 Linux binary dlopened `libssl.so.1.1`, `.1.0.2`, `.1.0.0`, `.10` or `.so`, never `.so.3`, so `make-pkg.sh` used to hunt for a 1.x library and on Linux x86_64 unpack Ubuntu's `libssl1.1` .deb. That went with the `netcoreapp3.0` build; the net10.0 runtime takes the host's OpenSSL 3. Measured on macOS only, which never needed it. `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1` is still set, so the tool needs no ICU.
- ⚠ **The gp4 rootdir.** `PkgTool.Core` resolves every file against `<rootdir>`, and a file in a directory nobody declared fails with "Sequence contains no elements". `create-gp4` wrote a fixed rootdir (sce_sys with about, sce_module, assets with five children), so `make-pkg.sh` carried a `gp4_patch_rootdir` that rebuilt it from what create-gp4 declared plus every ancestor of each `--extra` file. `orbis-elf gp4` derives the rootdir from the file list instead, so it declares exactly the directories the files live in and nothing else, and `gp4_patch_rootdir` is gone (ORB-26).
- `orig_path` is recorded as given and resolved against the `.gp4`'s own directory, so the tool runs inside the staging directory.

## deploy

- The console installs only from `/data/pkg`. The file is named `<name>-YYYYMMDD.pkg`, and the tests pass a name that identifies the build (doc-4).
- lftp retries a refused connection forever by default; `net:max-retries 2`, `net:timeout 10`, `net:reconnect-interval-base 4` and `xfer:timeout 60` bound it. Every lftp call checks its status and prints lftp's output.
- ⚠ The server answers only `cls -l <directory>`: `cls -l <file>` is empty and `ls -l <file>` gives 550. The size is field 4 of the directory line. Field 5 is the month in the host's locale, which once compared `sie` against a byte count, so the value is checked to be a number.
- The package is verified by size; `--also` files under 1 MiB are downloaded again and compared byte for byte. A matching size does not prove the package is the build you meant.

## logs

- `logs.sh klog` reads GoldHEN's klog on TCP 3232. The stream is not line-aligned, so it is split on newlines here, and each line gets the host's time (doc-4).
- `logs.sh [<name>]` fetches `/data/*.log` over FTP; the name is a fixed-string filter on the basename, because `/data` holds every log a title ever wrote. It lists the directory and picks names by `$NF`.
- Output goes to `build/ps4-logs/`.

## gen-icon0

Standard library only. Without `--source`, a two-tone tile whose hue comes from the title id. With
`--source`, an 8-bit non-interlaced PNG composited onto white, because the console shows a PNG with
alpha as a blank tile; anything else is refused by name.

## The libc heap, and why it is opt-in

**Sony's** `libSceLibcInternal` is loaded into every process whether a program links it or not, and
sizes its heap from two names it looks up in the executable at load time. liborbis defines them
(`orbis_bigheap.c`) as `SIZE_MAX` with extended allocation — Sony's "grow on demand" — but only for a
program that asks:

    -Wl,-u,sceLibcHeapSize -Wl,-u,sceLibcHeapExtendedAlloc

dEQP needs it: its static initialisers build the test hierarchy before `main` and exhaust the default
heap. It is opt-in because a grown libc heap takes direct memory the GPU driver's arena wants;
OpenGothic does not link it. ⚠ The names must be exported (`visibility("default")`): a hidden definition
is not found by the lookup, and the run fails the same way as without it.

This is Sony's libc, not orbsdk's: orbsdk's own allocator is jemalloc with its own page source
(decision-19, ORB-59), and the two heaps are unrelated. `runtime/crt/crt1.c` carries no copies of the
two names; it points the libc parameter's heap fields at *hidden weak* aliases that resolve to 0 unless
`orbis_bigheap.c` is in the link. doc-19's "The heap opt-in under this crt" has the measurement and why
the aliases have to be hidden.

## vkloader

The console has no Vulkan loader. Mesa's `libvulkan_radeon.a` exports only
`vk_icdGetInstanceProcAddr`, `vk_icdNegotiateLoaderICDInterfaceVersion` and
`vk_icdGetPhysicalDeviceProcAddr`. `vkloader.c` defines the pre-instance entry points by hand, and
`gen.py` writes `vkthunks.c` in the program's build directory, with a function for each other command in the driver's
`vulkan_core.h`. Those are weak, so a program with its own version of a command keeps it. `cmake` does this for a
program that uses `ps4-vkloader`; another build runs `gen.py --header <vulkan_core.h> --out <file>`.

- ⚠ The Vulkan headers are PUBLIC and come from the Mesa checkout the driver was built from; a different `vulkan_core.h` is a layout bug that compiles.
- The driver is linked `--whole-archive`, and only `libvulkan_radeon.a`: meson also emits addrlib and amd_common separately, and adding them gives duplicate symbols.
- It also needs Mesa's `subprojects/zlib-*/libz.a` (the shader cache calls deflate, inflate and crc32), `-lSceGnmDriver` and `-lSceVideoOut`, all INTERFACE so they reach the executable.

## orbis-new

`<sdk>/bin/orbis-new <name> [--type c|cpp|vulkan|sdl2]` (in a checkout `tools/orbis-new.sh`) makes a project from one of
the examples: `CMakeLists.txt`, the source, `build.sh` and `.gitignore`, with a random `TMPS` title id. `--check` lists
what is missing on the computer.

    ./build.sh ps4|ps5 [--deploy]

builds into `build/ps4` or `build/ps5`; `--deploy` builds the CMake target `deploy`, which copies the program to the console
at `ORBIS_CONSOLE`. The project takes the SDK from `ORBSDK`, or from the file `.orbsdk` (a clone has none, and takes the SDK on `PATH`), which `orbis-new` writes and git
ignores, so the project itself has no path of one computer in it.

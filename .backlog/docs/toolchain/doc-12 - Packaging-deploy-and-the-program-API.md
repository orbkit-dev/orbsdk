---
id: doc-12
title: 'Packaging, deploy and the program API'
type: guide
created_date: '2026-09-21 17:03'
updated_date: '2026-09-21 17:03'
---
ORB-41. What a program on orbsdk uses to build, package and reach the console, and the facts behind each tool. The tools came from orbis-porting-kit at 88508eb; their long comments were moved here.

## Layout

| path | what |
|---|---|
| `cmake/orbsdk/package.cmake` | `orbsdk_verify`, `orbis_create_eboot`, `orbis_create_pkg`; included by `cmake/Platform/Orbis.cmake` (`CMAKE_SYSTEM_NAME Orbis`) |
| `toolchain/` | `orbis-clang`, `orbis-pkg-config`, `orbis-cmake`, `orbis.ini`, copied into `<root>/bin` with the generated config files (doc-16) |
| `runtime/ps4-app` | the log sink and run-config policy, built by the consumer (ORB-40) |
| `runtime/vkloader` | `ps4-vkloader`, the vk* entry points over RADV |
| `examples/hello`, `examples/triangle` | ORBS00008 and ORBS00009; `tests/examples/build.sh` builds them |
| `tools/make-pkg.sh` | eboot.bin to .pkg |
| `tools/deploy.sh` | .pkg to `/data/pkg` over FTP, verified |
| `tools/logs.sh` | klog over TCP, or `/data/*.log` over FTP |
| `tools/gen-icon0.py` | icon0.png without ImageMagick |
| `tools/orbis-new.sh` | checks the host, then writes a project skeleton |
| `tools/check-wchar-link.sh` | fails a link that extracted a 16-bit wchar_t member of libc.a |

Every tool sources `scripts/env.sh`. Not carried over: `ps4-openorbis.cmake`, `orbis-tls.ld`, `orbis.ini.in`, `orbis-env.sh` and its path variables (`ORBIS_RUNTIME_DIR`, `ORBIS_PORTLIBS_DIR`, `ORBIS_WORK`, ...), the `ORBIS_CRT=sdk` option, the release bundle scripts and the CI workflows. Portlibs, their recipes, `patches/` and `orbis-patch` are ORB-46.

## The CMake API

- `orbsdk_verify()` belongs in the project, after `project()`: it compiles a test program, and while a toolchain file is read there is no compiler to compile it with. It asserts the pthread type sizes, `sizeof(pthread_mutex_t) == 40`, `sizeof(mode_t) == 2` and `SIGUSR1 == 30` with the project's own flags, so an `-I` or `-isystem` into another header tree fails the configure. It uses C when the project enabled C, otherwise C++.
- `orbis_create_eboot(<target>)` runs `orbis-elf build` with `--paid 0x3800000000000011` (ORB-26; it ran the SDK's `create-fself` before).
- `orbis_create_pkg(<target> TITLE_ID ... TITLE ...)` runs `tools/make-pkg.sh` after the build. Without `ICON`, `gen-icon0.py` makes one from the title id at configure time. An `ICON` is a link dependency, so a changed icon repackages. The content label is at most 16 characters; longer is an error, where the kit silently cut it.
- A program adds `runtime/ps4-app` and `runtime/vkloader` with `add_subdirectory("${ORBSDK_ROOT}/runtime/...")`. `ORBSDK_ROOT` is set by the toolchain file.

## make-pkg

The recipe is the OpenOrbis sample's: `PkgTool.Core sfo_new` and `sfo_setentry` write `sce_sys/param.sfo`, `orbis-elf gp4` writes `pkg.gp4` (`create-gp4` until ORB-26), and `PkgTool.Core pkg_build` makes the package. The content id is `IV0000-<TITLE_ID>_00-<label padded with 0 to 16>`. The SDK's `libc.prx` and `libSceFios2.prx` go into `sce_module/`.

- **OpenSSL.** The Linux `PkgTool.Core` dlopens `libssl.so.1.1`, `.1.0.2`, `.1.0.0`, `.10` or `.so`, never `.so.3`. On a host with only OpenSSL 3 the build succeeds and `pkg_build` then dies with "No usable version of libssl was found". The macOS build uses Apple's crypto. The script uses `PS4_PKGTOOL_OPENSSL_LIB`, then a host directory holding a 1.x soname, then on Linux x86_64 downloads Ubuntu's `libssl1.1` .deb into `$ORBSDK_WORK/orbsdk-openssl11`. It sets `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`, because the tool has no ICU.
- **The gp4 rootdir.** `PkgTool.Core` resolves every file against `<rootdir>`, and a file in a directory nobody declared fails with "Sequence contains no elements". `create-gp4` wrote a fixed rootdir (sce_sys with about, sce_module, assets with five children), so `make-pkg.sh` carried a `gp4_patch_rootdir` that rebuilt it from what create-gp4 declared plus every ancestor of each `--extra` file. `orbis-elf gp4` derives the rootdir from the file list instead, so it declares exactly the directories the files live in and nothing else, and `gp4_patch_rootdir` is gone (ORB-26).
- `orig_path` is recorded as given and resolved against the `.gp4`'s own directory, so the tool runs inside the staging directory.

## deploy

- The console installs only from `/data/pkg`. The file is named `<name>-YYYYMMDD.pkg`, and the tests pass a name that identifies the build (doc-4).
- lftp retries a refused connection forever by default; `net:max-retries 2`, `net:timeout 10`, `net:reconnect-interval-base 4` and `xfer:timeout 60` bound it. Every lftp call checks its status and prints lftp's output.
- The server answers only `cls -l <directory>`: `cls -l <file>` is empty and `ls -l <file>` gives 550. The size is field 4 of the directory line. Field 5 is the month in the host's locale, which once compared `sie` against a byte count. The value is checked to be a number.
- The package is verified by size; `--also` files under 1 MiB are downloaded again and compared byte for byte. A matching size does not prove the package is the build you meant.

## logs

- `logs.sh klog` reads GoldHEN's klog on TCP 3232. The stream is not line-aligned, so it is split on newlines here, and each line gets the host's time (doc-4).
- `logs.sh [<name>]` fetches `/data/*.log` over FTP; the name is a fixed-string filter on the basename, because `/data` holds every log a title ever wrote. It lists the directory and picks names by `$NF`.
- Output goes to `build/ps4-logs/`.

## gen-icon0

Standard library only. Without `--source`, a two-tone tile whose hue comes from the title id. With `--source`, an 8-bit non-interlaced PNG composited onto white, because the console shows a PNG with alpha as a blank tile; anything else is refused by name.

## The libc heap

The SDK's libc sizes its heap from two names it looks up in the executable at load time. liborbis defines them (`orbis_bigheap.c`) as `SIZE_MAX` with extended allocation, the SDK's "grow on demand", but only for a program that asks:

    -Wl,-u,sceLibcHeapSize -Wl,-u,sceLibcHeapExtendedAlloc

dEQP needs it: its static initialisers build the test hierarchy before `main` and exhaust the default heap. It is opt-in because a grown libc heap takes direct memory the GPU driver's arena wants; OpenGothic does not link it. The names must be exported (`visibility("default")`): a hidden definition is not found by the lookup, and the run fails the same way as without it. crt1's own copies of the two are local, so there is no clash.

## vkloader

The console has no Vulkan loader. Mesa's `libvulkan_radeon.a` exports only `vk_icdGetInstanceProcAddr`, `vk_icdNegotiateLoaderICDInterfaceVersion` and `vk_icdGetPhysicalDeviceProcAddr`. `vkloader.c` defines the pre-instance entry points by hand, and `vkthunks.c`, generated by `gen.py` from `vulkan_core.h`, forwards the rest; re-running `gen.py` must leave `git diff` empty.

- The Vulkan headers are PUBLIC and come from the Mesa checkout the driver was built from; a different `vulkan_core.h` is a layout bug that compiles.
- The driver is linked `--whole-archive`, and only `libvulkan_radeon.a`: meson also emits addrlib and amd_common separately, and adding them gives duplicate symbols.
- It also needs Mesa's `subprojects/zlib-*/libz.a` (the shader cache calls deflate, inflate and crc32), `-lSceGnmDriver` and `-lSceVideoOut`, all INTERFACE so they reach the executable.

## orbis-new

`--check` reports the host tools, Rosetta on macOS (the SDK's packaging tools are x86_64), the pinned LLVM, the SDK, orbsdk's runtimes and sysroot, and Mesa for `--type vulkan`. A project gets a `CMakeLists.txt` on `cmake/orbsdk.cmake`, a random `TMPS` title id and a `build.sh` that deploys through `tools/deploy.sh`.

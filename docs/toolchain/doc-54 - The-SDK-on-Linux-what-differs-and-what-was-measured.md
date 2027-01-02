---
id: doc-54
title: 'The SDK on Linux: what differs, and what was measured'
type: guide
created_date: '2027-01-01'
---
The archive is made for macOS on ARM64 and for Linux on ARM64 and x86-64. `ci/linux/Dockerfile` is a Linux system that can
build it, and `ci/linux/try-archive.sh` installs a Linux archive on clean systems and builds projects with it.

## The same bytes

Measured on 2027-01-01 between macOS and Linux, for both consoles:

- every file of the sysroot and of `bin/` is the same, 3138 and 3157 files;
- `eboot.bin` of `examples/hello` is the same when it is built in the same directory;
- of the 315 files of the portlibs, five differ. Four are what CMake writes for `find_package`, which depends on CMake's version.
  The fifth is `libgallium-*.a`: Mesa's `zink_instance.py` adds `VK_KHR_portability_enumeration` when the computer that builds is a
  Mac, and not when the target is. Our Vulkan driver does not have that extension, so zink does not use it (orb-misc.41).

Mesa also had the path between the source and the build directory in `__FILE__`. `ports/libraries/orbis-mesa.sh` now maps that path to `mesa/`.

What had to change for that: the reader of `nsswitch.conf` was made by the host's bison and flex. `runtime/libc/nss` has it
now, made once by byacc and flex of the pinned nixpkgs. The three empty archives say their format, because llvm-ar otherwise
takes the host's.

## What a program from the archive may need

- **PkgTool.Core** is built with Microsoft's .NET SDK. The one of nixpkgs makes a program that loads libraries from `/nix`:
  brotli on macOS; OpenSSL, ICU, Kerberos and libstdc++ on Linux. It ran on the computer that built it and on no other.
  `tests/sdk/check.sh` looks at what the program loads. It is built without ICU, because .NET stops at once where a system
  has none.
- **LLVM's `ld.lld` for Linux** needs `libxml2.so.2`. Ubuntu 24.04 and Debian 13 have it. Ubuntu 26.04 has only
  `libxml2.so.16`, and Fedora 45 has the old one in the package `libxml2_2.13`. lld calls libxml2 for the manifests of Windows
  programs only, so the archive has a library of that name whose functions stop the program (`toolchain/libxml2.c`), and
  `install.sh` puts it beside LLVM where the linker does not start without it. `package-sdk.sh` refuses to make an archive
  when the functions are not exactly those that lld asks for, which a new LLVM can change.
- A checkout has no such help: `scripts/build-sdk.sh` needs the system's `libxml2.so.2`.

## Packages

| system | packages |
|---|---|
| Ubuntu 24.04 and 26.04, Debian 13 | `ca-certificates cmake ninja-build python3 lftp glslang-tools zstd curl xz-utils netcat-openbsd` |
| Fedora | `cmake ninja-build python3 lftp glslang zstd curl xz tar nmap-ncat` |

On 2027-01-01 the archive was installed on each of these with only these packages, and built a c, cpp, vulkan and sdl2 project for
both consoles: Ubuntu 24.04, Ubuntu 26.04 and Fedora 45 on ARM64 and x86-64, and Debian 13 on x86-64, which also downloaded LLVM.
`tests/run.sh` and `tests/sdk/check.sh` passed on Ubuntu 24.04 on both.

## ⚠ A test that ends its pipe with `grep -q`

`grep -q` leaves at the first match, the program before it is then stopped by SIGPIPE, and with `pipefail` the whole pipe has
failed. On Linux `nm … | grep -q name` failed in about half of the runs. `! nm … | grep -q name` is worse, because it passes
when the name is there. Behind a program that writes more than a few lines, use `grep name >/dev/null`.

## Running x86-64 on a Mac

Docker runs it under emulation: a sysroot takes 8 minutes there and 14 seconds on ARM64. CI should use a real x86-64 computer.

Under that emulation the `tar` of Ubuntu 26.04 and Fedora 45 cannot unpack any archive: "Function not implemented". The same systems
unpack it on ARM64. On x86-64 they were tested with the archive unpacked by Python, so their own `tar` was not seen on a real one.

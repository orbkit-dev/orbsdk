---
id: doc-17
title: 'The SDK artifact: an installed root in one archive'
type: guide
created_date: '2026-09-22 11:56'
---


ORB-16. `scripts/package-sdk.sh` turns a built checkout into `build/dist/orbsdk-<VERSION>-<host>.tar.zst`,
and `install.sh` inside it finishes the install. `tests/sdk/check.sh` checks both.

## Layout

    orbsdk-0.1.0-macos-arm64/
      install.sh              fetches the LLVM, creates portlibs/
      bin/                    orbis-clang and its config files, orbis-cmake, orbis-pkg-config, orbis.ini (doc-16)
      sysroot/                the assembled sysroot (ORB-11)
      share/orbsdk/           cmake/ (toolchain file, Platform/Orbis.cmake), runtime/{ps4-app,vkloader},
                              tools/{make-pkg.sh,gen-icon0.py,deploy.sh,logs.sh}, scripts/env.sh,
                              llvm.lock, VERSION, LICENSE, .orbsdk-installed
      libexec/openorbis/      the OpenOrbis tools packaging still needs, with LICENSE (GPL-3.0) and NOTICE
      llvm/                   after install.sh: the pinned release
      portlibs/               after install.sh: empty; the default portlibs prefix

`share/orbsdk/.orbsdk-installed` is how `scripts/env.sh` and `cmake/orbsdk.cmake` know they are in an
installed root rather than a checkout: the build directory is the root itself, the OpenOrbis tools
are `libexec/openorbis`, and the LLVM is `llvm/`. `libexec/openorbis/lib` is a link to
`sysroot/usr/lib`, because create-fself reads the import stubs from there.

## LLVM is not in the archive

The pinned release is 1.5 GB compressed and 7.3 GB unpacked, against 30 MB for everything else.
`install.sh` downloads the file `llvm.lock` names for the host and checks its sha256. When the same
version is already in `~/.orbis/llvm` (a checkout's `scripts/fetch-llvm.sh` put it there), it clones
that instead: `cp -c` on APFS and `cp --reflink=auto` on Linux share the blocks, so an install takes
seconds and no space.

## Reproducible

The archive's names are sorted, owners are 0:0, every time is the last commit's, and modes are 0644
or 0755. Two packagings of the same tree give the same archive, and two builds of the runtimes and
sysroot give the same sysroot (`tests/sdk/check.sh --rebuild`).

A program built from the installed root with an empty environment - the system's bash 3.2 first on
`PATH` - is byte-identical to the same program built from the checkout, as far as `eboot.bin`.
create-fself records the path of the ELF it was given, so both builds use the same directory.
PkgTool.Core writes a different `.pkg` on every run from the same `eboot.bin`, so a `.pkg` is never
compared.

## Not done yet

decision-14 ends here in principle: this is the first thing somebody else would download. The
archive is built and checked locally, on one host (macos-arm64). CI, the other hosts and a setup
action wrap `package-sdk.sh` and `tests/sdk/check.sh` when a release needs them.

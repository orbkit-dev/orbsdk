---
id: doc-17
title: 'The SDK artifact: an installed root in one archive'
type: guide
created_date: '2026-09-22 11:56'
updated_date: '2026-09-23 09:52'
---
ORB-16. `scripts/package-sdk.sh` turns a built checkout into `build/dist/orbsdk-<VERSION>-<host>.tar.zst`,
and `install.sh` inside it finishes the install. `tests/sdk/check.sh` checks both.

## Layout

    orbsdk-0.1.0-macos-arm64/
      install.sh              fetches the LLVM, creates portlibs/
      bin/                    orbis-clang and its config files, orbis-cmake, orbis-pkg-config,
                              orbis-elf, orbis.ini (doc-16)
      sysroot/                the assembled sysroot (ORB-11)
      share/orbsdk/           cmake/ (toolchain file, Platform/Orbis.cmake), runtime/{ps4-app,vkloader},
                              tools/{orbis-elf.py,orbis-nids.py,nids/,make-pkg.sh,gen-icon0.py,
                              deploy.sh,logs.sh}, nids/, scripts/env.sh,
                              llvm.lock, freebsd.lock, VERSION, LICENSE, .orbsdk-installed
      libexec/openorbis/      PkgTool.Core and the two .prx modules a package carries, with LICENSE
                              (GPL-3.0) and a generated NOTICE. ⚠ create-fself, create-gp4 and readoelf
                              are deliberately absent since ORB-26; tools/orbis-elf.py replaces all
                              three, so no GPL-3.0 object ships without its source. `bin/orbis-elf`
                              travels, `bin/orbis-create-fself` is deleted from the archive (doc-18)
      portlibs/               Mesa, SDL2 and zlib built on this sysroot (decision-17)
      llvm/                   after install.sh: the pinned release

`share/orbsdk/.orbsdk-installed` is how `scripts/env.sh` and `cmake/orbsdk.cmake` know they are in an
installed root rather than a checkout: the build directory is the root itself, the OpenOrbis tools are
`libexec/openorbis`, and the LLVM is `llvm/`. `sysroot/NOTICE.md` says where each part of the sysroot
comes from.

⚠ No `__pycache__` travels. A `.pyc` records the absolute path of the `.py` it was compiled from, so
shipping one puts the packaging checkout's path inside the archive and `tests/sdk/check.sh` fails with
"the installed SDK names this checkout". It is also a reproducibility hazard: whether the directory has
ever been imported from decides what the archive contains.

## ORBIS_SDK (ORB-37)

A consumer needs nothing but the root: `<root>/bin/orbis-cmake`, or
`-DCMAKE_TOOLCHAIN_FILE=<root>/share/orbsdk/cmake/orbsdk.cmake`, or `CC=<root>/bin/orbis-clang`. Every
tool finds the rest beside itself. No `OO_PS4_TOOLCHAIN`, `ORBIS_COMPAT_DIR`, `ORBIS_KIT_DIR` or
`ORBIS_MESA_*` is read. CMake projects get the OpenOrbis tools as `ORBSDK_OPENORBIS`.

In a checkout, `ORBIS_SDK=<root>` makes `scripts/env.sh` take every build product from that root:
sysroot, `bin/`, portlibs, OpenOrbis tools and LLVM, and `ORBSDK_TOOLCHAIN` becomes the root's toolchain
file. The test scripts use it, which is how `tests/sdk/check.sh --products` builds the smoke test, hello,
triangle and OpenGothic from an installed root with nothing else set and compares them with the same
programs built from the checkout. Without `ORBIS_SDK`, everything comes from the checkout's `build/` as
before; the sibling product checkouts (OpenGothic, RetroArch, ...) stay test inputs.

## LLVM is not in the archive

The pinned release is 1.5 GB compressed and 7.3 GB unpacked, against 30 MB for everything else.
`install.sh` downloads the file `llvm.lock` names for the host and checks its sha256. When the same
version is already in `~/.orbis/llvm` (a checkout's `scripts/fetch-llvm.sh` put it there), it clones that
instead: `cp -c` on APFS and `cp --reflink=auto` on Linux share the blocks, so an install takes seconds
and no space.

## Reproducible

The archive's names are sorted, owners are 0:0, every time is the last commit's, and modes are 0644 or
0755. Two packagings of the same tree give the same archive, and two builds of the runtimes and sysroot
give the same sysroot (`tests/sdk/check.sh --rebuild`).

A program built from the installed root with an empty environment — the system's bash 3.2 first on
`PATH` — is byte-identical to the same program built from the checkout, as far as `eboot.bin`, and it no
longer matters which directory either build ran in. `create-fself` recorded
`DT_SCE_ORIGINAL_FILENAME` as the path it was handed, which in the old images was an absolute host path
including the developer's home directory; `orbis-elf` reduces it to the input's basename, which is one of
its two deliberate differences from the tool it replaced (doc-22 section 9). The leak is gone from the
artifact with it.

⚠ `PkgTool.Core` writes a different `.pkg` on every run from the same `eboot.bin`, so a `.pkg` is never
compared.

## Not done yet

decision-14 ends here in principle: this is the first thing somebody else would download. The archive is
built and checked locally, on one host (macos-arm64). CI, the other hosts and a setup action wrap
`package-sdk.sh` and `tests/sdk/check.sh` when a release needs them.

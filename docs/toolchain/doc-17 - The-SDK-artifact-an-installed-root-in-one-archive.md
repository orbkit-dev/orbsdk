---
id: doc-17
title: 'The SDK artifact: an installed root in one archive'
type: guide
created_date: '2026-09-22 11:56'
updated_date: '2026-09-24 16:37'
---
ORB-16. `scripts/package-sdk.sh` turns a built checkout into `build/dist/orbsdk-<VERSION>-<host>.tar.zst`,
and `install.sh` inside it finishes the install. `tests/sdk/check.sh` checks both.

## Layout

    orbsdk-0.1.0-macos-arm64/
      install.sh              fetches the LLVM
      LICENSES.md             the licences of the libraries, and what to publish with a program (doc-53)
      bin/                    orbis-new (doc-12), orbis-clang and its config files, orbis-cmake,
                              orbis-pkg-config, orbis-elf, orbis.ini (doc-16)
      sysroot/                the assembled sysroot (ORB-11)
      share/orbsdk/           cmake/ (toolchain file, Platform/Orbis.cmake), runtime/{ps4-app,vkloader,x11},
                              examples/, tools/{orbis-new.sh,orbis-elf.py,orbis-nids.py,nids/,make-pkg.sh,gen-icon0.py,
                              deploy.sh,logs.sh}, nids/, scripts/env.sh,
                              llvm.lock, freebsd.lock, VERSION, LICENSE, .orbsdk-installed
      libexec/liborbispkg/    PkgTool.Core built from orbsdk's LibOrbisPkg fork, with the licence
                              texts and a NOTICE naming the fork and commit as the source
                              (ORB-79.3.2). ⚠ Nothing in the archive comes from the predecessor SDK's
                              tree any more: create-fself, create-gp4 and readoelf went in ORB-26, the
                              two .prx modules in ORB-79.4, PkgTool.Core's copy in ORB-79.3.2.
      portlibs/               Mesa, SDL2 and zlib built on this sysroot (decision-17)
      prospero/               the PlayStation 5's bin/ (prospero-clang, prospero-cmake, ...), sysroot/ and portlibs/,
                              as in the build directory (decision-29)
      libexec/llvm/           Linux only: libxml2.so.2 for a system that has none (doc-54)
      llvm/                   after install.sh: the pinned release

`share/orbsdk/.orbsdk-installed` is how `scripts/env.sh` and `cmake/orbsdk.cmake` know they are in an
installed root rather than a checkout: the build directory is the root itself, PkgTool.Core is
`libexec/liborbispkg`, and the LLVM is `llvm/`. `sysroot/NOTICE.md` says where each part of the sysroot
comes from.

⚠ No `__pycache__` travels. A `.pyc` records the absolute path of the `.py` it was compiled from, so
shipping one puts the packaging checkout's path inside the archive and `tests/sdk/check.sh` fails with
"the installed SDK names this checkout". It is also a reproducibility hazard: whether the directory has
ever been imported from decides what the archive contains.

## ORBIS_SDK (ORB-37)

A consumer needs nothing but the root: `<root>/bin/orbis-cmake`, or
`-DCMAKE_TOOLCHAIN_FILE=<root>/share/orbsdk/cmake/orbsdk.cmake`, or `CC=<root>/bin/orbis-clang`. Every
tool finds the rest beside itself. No `ORBIS_COMPAT_DIR`, `ORBIS_KIT_DIR` or
`ORBIS_MESA_*` is read. CMake projects get the packager as `ORBSDK_PKGTOOL`.

In a checkout, `ORBIS_SDK=<root>` makes `scripts/env.sh` take every build product from that root:
sysroot, `bin/`, portlibs, the packager and LLVM, and `ORBSDK_TOOLCHAIN` becomes the root's toolchain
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

⚠ Two `make-pkg.sh` runs over the same `eboot.bin` give two different `.pkg` files, so a `.pkg` is never
compared. **The tool is not the cause**: `pkg_build` is deterministic — two runs over one `.gp4` and one
stage differ in 0 bytes (measured in ORB-79.3.2). The difference is the `.gp4`'s `volume_ts`, which
`orbis-elf gp4` sets to the time of the run, and which changes about 1,455 bytes of the package.

## Not done yet

decision-14 ends here in principle: this is the first thing somebody else would download. The archive is
built and checked locally, on macOS and on Linux (doc-54). CI and a setup action wrap
`package-sdk.sh` and `tests/sdk/check.sh` when a release needs them.

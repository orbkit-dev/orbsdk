---
id: doc-53
title: Licence texts, and no paths of the build machine
type: guide
created_date: '2027-01-01 10:30'
---
What the archive (doc-17) carries of other people's licences, and how it is kept free of the paths of the computer that built it.

## Licence texts

`LICENSES.md` at the root of the archive is the page for a developer: each library, its licence, and the directory with the texts to
publish with a program. Its source is `toolchain/LICENSES.md`.

| texts | written by |
|---|---|
| `sysroot/usr/share/licenses/FreeBSD` | `scripts/build-libc.sh` |
| `sysroot/usr/share/licenses/{LLVM,orbsdk}` | `scripts/build-runtimes.sh` |
| `portlibs/share/licenses/<library>` | the build script or the recipe in `ports/` |
| `libexec/liborbispkg` | `scripts/build-pkgtool.sh` |

FreeBSD, Mesa and others have no one file with all their notices: each source file has its own. `scripts/notices.py` collects them. It
asks ninja which sources and headers the objects were compiled from (`ninja -t deps`), takes every comment with a copyright notice
from those files, and prints each different one once. So the list follows the build, and nobody maintains it. It can hold a notice of a
header that left nothing in the object, or of a tool that ran during the build; that does no harm.

`NOTICES` is made again with each build of its library, in the same order, so the archive stays reproducible.

## Paths

An object gets a path of the build machine through `__FILE__`, which `assert` uses. The libc, LLVM's runtimes and SDL2 are compiled
with `-ffile-prefix-map`, which writes `freebsd/...`, `llvm/...` and `SDL2/...` instead. Meson names an object after the
whole path of its source, so `scripts/build-libc.sh` renames the members of the archives that it puts into the sysroot. The `.pc` files of the portlibs had the prefix
of the build as well, and `pkg-config` gave it to a program in an installed SDK, where it does not exist. `tools/orbis-portlib.sh`
writes them relative to their own place. PkgTool.Core is built without the name of its debug file.

## The checks

`tests/sdk/check.sh` fails when `LICENSES.md` does not name a library of the archive, when a directory that it names has no text, and
when a file of the archive has the home directory, the checkout, the cache or the work directory in it.

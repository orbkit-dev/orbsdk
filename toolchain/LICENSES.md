# Licences

orbsdk's own code is under the MIT or the BSD-2-Clause licence, and each file says which. This page is about the libraries of
others that the SDK ships as binaries, and about what to publish with a program.

## What to publish with your program

A program contains the code of the libraries that it links, and their licences ask for their notices in a copy of it. Put the files
of the directories below beside your download, or into the package. The PlayStation 5's are at the same places in `prospero/`.

Every program contains these:

| libraries | licence | texts |
|---|---|---|
| `libc.a`, `libm.a`, `libstdthreads.a` | BSD and similar | `sysroot/usr/share/licenses/FreeBSD` |
| `libc++.a`, `libc++abi.a`, `libc++experimental.a`, `libunwind.a`, `libclang_rt.builtins-x86_64.a` | Apache-2.0 with the LLVM exception, which asks for nothing with a program | `sysroot/usr/share/licenses/LLVM` |
| `liborbis.a`, `liborbsdk-overrides.a`, `crt1.o`, `crtlib.o`, `crttls.o` | MIT or BSD-2-Clause | `sysroot/usr/share/licenses/orbsdk` |

A program contains these when it links them:

| libraries | licence | texts |
|---|---|---|
| `libvulkan_radeon.a`, `libEGL.a`, `libGLESv2.a`, `libGLESv1_CM.a`, `libgallium-*.a` | MIT and similar | `portlibs/share/licenses/orbis-mesa` |
| `libGL.a` | MIT, and it uses Mesa | `sysroot/usr/share/licenses/orbsdk` |
| `libSDL2.a` | zlib | `portlibs/share/licenses/SDL2` |
| `libSDL2_mixer.a` | zlib, and the licences of its decoders | `portlibs/share/licenses/SDL2_mixer` |
| `libopenal.a` | **LGPL-2.0-or-later**, see below | `portlibs/share/licenses/openal-soft` |
| `libfreetype.a` | the FreeType License, `FTL.TXT`, or GPL-2.0 | `portlibs/share/licenses/freetype` |
| `libz.a` | zlib | `portlibs/share/licenses/zlib` |

`libdl.a`, `libpthread.a` and `librt.a` are empty. The `.so` files of `sysroot/usr/lib` are for the linker, and no program contains them.

**OpenAL Soft is under the LGPL, and the SDK links it statically.** A person who has your program must be able to link it again with
a changed OpenAL Soft. A program whose source is public fulfils this with its source and its build instructions. For any other
program, publish its object files too, or do not use the library.

## What only runs on your computer

`libexec/liborbispkg/PkgTool.Core` writes the packages. It is under the LGPL-3.0 and contains the .NET runtime; its texts are beside
it, and `NOTICE` names its source. Nothing of it is in a package. `install.sh` downloads LLVM, which has its own licence texts.

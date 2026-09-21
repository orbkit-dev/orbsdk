// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* The kit's runtime library, named and versioned.
 *
 * `liborbis-runtime.a` is the platform API a program on this console CALLS BY NAME, because the
 * facility exists and the SDK ships no wrapper: executable memory (<orbis_jit.h>), the crash
 * handlers and the ctype probe (<orbis_boot.h>), the on-screen keyboard (<orbis_ime.h>) and the
 * "where am I, where is content" question a .pkg cannot answer from argv (<orbis_data.h>). It is
 * the exact complement of orbis-compat, which corrects what the SDK gets WRONG and is reached by
 * the linker and the preprocessor without anybody writing a name down.
 *
 * ⚠ THE DEPENDENCY RUNS ONE WAY, ALWAYS. This library calls the overlay - orbis_env_get for its
 * knobs, orbis_report and orbis_log for the channel a dying process still has, orbis::mmapDirect*
 * for the map a crash handler walks. The overlay calls nothing here and must not, or "the overlay
 * may shrink one day" stops being true of the overlay.
 *
 * ⚠ AND THE TWO ARE LINKED DIFFERENTLY, WHICH IS THE WHOLE REASON THEY ARE TWO ARCHIVES.
 * liborbis-compat.a is force-loaded (`-Wl,--whole-archive`) because nothing references an
 * interposer: __mmap, backtrace and the rest exist to be preferred over the SDK's definitions of
 * the same names, and a linker pulls an archive member in only when something already wants it.
 * liborbis-runtime.a is linked ON DEMAND, and that is not an optimisation - it is the statement
 * that a program which never recompiles code does not get a JIT arena, and a program which never
 * installs a crash handler does not get one. Measured 2026-09-20 with `ld.lld --why-extract` on
 * the kit's examples/hello: 0 members extracted; on OpenGothic: orbis_boot.o and nothing else.
 *
 * ⚠ A FEATURE MACRO, NOT A PLATFORM MACRO. __ORBIS__, __PS4__, PS4 and ORBIS say which console;
 * this says which library, the way HAVE_LIBNX does and the way a fifth spelling of the platform
 * would not (PLAN-kit-boundary-20260919 §4). Code that must compile against both Sony's SDK and
 * this one writes
 *
 *     #if defined(__ORBIS__) && __has_include(<orbis_runtime.h>)
 *
 * and is then honest about what it links. The version is read back out of these three lines by
 * runtime/CMakeLists.txt, so OrbisRuntimeConfigVersion.cmake and orbis-runtime.pc cannot drift
 * from the header - the same rule SDL2/orbis/CMakeLists.txt follows for SDL_version.h.
 */
#ifndef ORBIS_RUNTIME_H__
#define ORBIS_RUNTIME_H__

#define ORBIS_RUNTIME_VERSION_MAJOR 1
#define ORBIS_RUNTIME_VERSION_MINOR 0
#define ORBIS_RUNTIME_VERSION_PATCH 0

#define ORBIS_RUNTIME_VERSION \
   (ORBIS_RUNTIME_VERSION_MAJOR * 10000 + ORBIS_RUNTIME_VERSION_MINOR * 100 + \
    ORBIS_RUNTIME_VERSION_PATCH)

#endif /* ORBIS_RUNTIME_H__ */

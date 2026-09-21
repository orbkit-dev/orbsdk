/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * mode_t is sixteen bits on this kernel. This file makes the headers say so. ORB-1 criterion 3.
 *
 * THE DEFECT IS ONE LINE, AND THE CORRECT LINE WAS ALREADY THERE. The SDK's bits/alltypes.h
 * contains two definitions of mode_t:
 *
 *     line  51   typedef unsigned int   mode_t;    in the arch-specific block at the top
 *     line 184   typedef unsigned short mode_t;    in the generic block below it
 *
 * Both are guarded by musl's `__NEED_mode_t && !__DEFINED_mode_t`. The first one to run defines
 * `__DEFINED_mode_t`, so the arch override wins and the correct generic definition is dead code.
 * Every field of struct stat after st_mode then sits two bytes late, st_size lands at 0x50 instead
 * of the kernel's 0x48 — where the kernel has st_ctim.tv_nsec, which is 0 — and
 * std::filesystem::file_size returns 0. In the predecessor tree that one zero made OpenGothic drop
 * all fifteen game archives without a word.
 *
 * st_nlink is at 0x0a and reads 0, and both of those are correct. An earlier version of this
 * comment called it an open question, and one before that claimed the offset was wrong; the second
 * claim was false and the first is now settled. Measured on hardware 2026-09-21 from the raw buffer:
 * st_mode at 0x08 and st_atim at 0x18 both carry correct values, and the sixteen bytes between them
 * only fit FreeBSD 9's order. The filesystem under /data writes zero for st_dev, st_ino and st_nlink
 * — for files and directories alike. That is a fact about the filesystem, not about this header, and
 * its consequences for ports are in doc-5.
 *
 * THE CORRECTION uses the same guard the SDK uses: define mode_t first, set __DEFINED_mode_t, and
 * the SDK's line 51 skips itself. This is the mechanism the predecessor overlay already used for the
 * four pthread attribute types.
 *
 * WHY THIS WAS NOT DONE BEFORE, and why it is safe now. The prebuilt libc++ 11 in the SDK reads
 * st_size at the wide offset, so narrowing mode_t in the headers alone would have made every C++
 * file size wrong in a new way. libc++ is now ours and built against these headers (decision-2), so
 * the headers and the C++ runtime agree.
 *
 * ⚠ WHAT THIS DOES NOT FIX. The SDK's prebuilt libc.a was compiled with the wide layout, and a dozen
 * of its members call stat and then read the fields themselves: __map_file, fdopendir, ftok,
 * get_current_dir_name, getspnam_r, glob, mktemp, nftw, realpath, tempnam, tmpnam, ttyname_r. They
 * are already compiled. ⚠ An earlier version of this comment said narrowing the header "neither
 * helps nor harms them". That was wrong: with the predecessor's stat interposer their stat calls
 * were translated into the wide layout they expect, and orbsdk removes that interposer (decision-16). They
 * now receive the kernel's layout. Those that read only st_mode are unaffected — it is at 0x08 in
 * both — but __map_file sizes an mmap from st_size and now reads it from 0x50, where the kernel keeps
 * st_blocks. They are fixed by replacing the C library (decision-4), not by any header. See doc-6.
 *
 * ⚠ NO INCLUDE GUARD, deliberately, like the file it shadows. musl includes bits/alltypes.h many
 * times with a different set of __NEED_ macros each time, and a guard would make every inclusion
 * after the first a no-op.
 */

/* ---- from the predecessor overlay, orbis-compat include/bits/alltypes.h at ff3c795 (ORB-39) ---- */
// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* Corrected pthread type sizes for the PlayStation 4, ahead of the toolchain's own header.
 *
 * The SDK ships musl's declarations over Sony's implementation, and Sony's is FreeBSD-derived:
 * every one of these types is an opaque pointer there, while musl stores state inline. Where
 * musl's type is LARGER the mismatch is harmless - Sony writes eight bytes into forty. The four
 * below are the ones musl declares SMALLER than Sony writes, so each is a live overrun.
 *
 * musl guards every typedef with __DEFINED_<name>, so defining one here suppresses its own. The
 * toolchain's file still supplies the other 152 types; this is not a copy of it.
 *
 * ⚠ pthread_mutex_t, pthread_cond_t and pthread_rwlock_t are DELIBERATELY NOT corrected, and this
 * is where we part company with OpenOrbis/musl PR #29. std::mutex embeds pthread_mutex_t, and the
 * toolchain's libc++.a and libc++abi.a are prebuilt against musl's 40-byte version. Shrinking it
 * here would silently disagree with every archive we did not build. Oversized is safe; that is the
 * whole reason this port has worked so far.
 *
 * pthread_once_t is not corrected because it does not need to be: MEASURED on hardware, Sony's
 * pthread_once writes ONE byte into it. Four is enough, musl is right, and the interposer this
 * repository once planned for it is not needed. See README section 3.
 */

#if defined(__NEED_pthread_mutexattr_t) && !defined(__DEFINED_pthread_mutexattr_t)
typedef struct { void *__opaque; } pthread_mutexattr_t;
#define __DEFINED_pthread_mutexattr_t
#endif

#if defined(__NEED_pthread_condattr_t) && !defined(__DEFINED_pthread_condattr_t)
typedef struct { void *__opaque; } pthread_condattr_t;
#define __DEFINED_pthread_condattr_t
#endif

#if defined(__NEED_pthread_barrierattr_t) && !defined(__DEFINED_pthread_barrierattr_t)
typedef struct { void *__opaque; } pthread_barrierattr_t;
#define __DEFINED_pthread_barrierattr_t
#endif

#if defined(__NEED_pthread_spinlock_t) && !defined(__DEFINED_pthread_spinlock_t)
typedef void *pthread_spinlock_t;
#define __DEFINED_pthread_spinlock_t
#endif

/* ⚠ wchar_t IS SIXTEEN BITS IN THIS SDK'S C HEADERS AND THIRTY-TWO EVERYWHERE ELSE, and that is a
 * live data corruption rather than a papercut.
 *
 * The SDK's own bits/alltypes.h says `typedef unsigned short wchar_t` for C. clang targeting
 * x86_64-pc-freebsd12-elf says `__WCHAR_TYPE__ int`, `__WCHAR_WIDTH__ 32` - measured with
 * `clang --target=... -dM -E -` - and in C++ wchar_t is a keyword, so the compiler wins there
 * whatever a header says. The prebuilt libc++.a agrees with the compiler.
 *
 * So a C translation unit and a C++ translation unit in one program disagreed about the width of
 * the same type, and the SDK's libc.a sided with neither consistently: its wide functions were
 * compiled against the 16-bit typedef and walk two-byte elements - wmemcpy copies with
 * `movw (%r8,%rdx,2)`, wcslen tests `cmpw $0,2(%rdi,%rax)`. Every std::wstring a C++ port builds
 * therefore went through a libc reading half of each character. First victim on record: a static
 * initializer in sonic3air's librmx FileIO.cpp, SIGSEGV in wmemcpy BEFORE main(), with klog as the
 * only witness.
 *
 * Correcting the typedef alone would make C agree with C++ and leave both wrong against libc.a, so
 * this arrives together with src/orbis_wchar32.c, which replaces those libc.a members whole. The
 * header and the implementation are one change and must not be separated.
 *
 * ⚠ NOT GUARDED BY __NEED_wchar_t, unlike everything above it. musl only defines wchar_t when a
 * header asks for it, but the damage is done by code that gets the type from the COMPILER (all of
 * C++) meeting code that got it from the header. Defining it here whenever C is being compiled is
 * what makes the two agree; __DEFINED_wchar_t then suppresses musl's, exactly as above.
 */
#if !defined(__cplusplus) && !defined(__DEFINED_wchar_t)
typedef __WCHAR_TYPE__ wchar_t;
#define __DEFINED_wchar_t
#endif

/* No include guard, on purpose: alltypes.h is included many times with different __NEED_ macros. */

/* ---- orbsdk: the kernel's mode_t ---- */
#if defined(__NEED_mode_t) && !defined(__DEFINED_mode_t)
typedef unsigned short mode_t;
#define __DEFINED_mode_t
#endif

#include_next <bits/alltypes.h>

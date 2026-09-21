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

#if defined(__NEED_mode_t) && !defined(__DEFINED_mode_t)
typedef unsigned short mode_t;
#define __DEFINED_mode_t
#endif

#include_next <bits/alltypes.h>

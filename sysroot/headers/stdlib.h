/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * <stdlib.h> plus the arc4random family, which this C library does not have and libc++ requires.
 *
 * THE DEFECT. libc++ selects its `random_device` implementation in `__config` by platform, and the
 * FreeBSD arm selects `_LIBCPP_USING_ARC4_RANDOM`:
 *
 *     unsigned random_device::operator()() { return arc4random(); }   (libcxx/src/random.cpp:64)
 *
 * Both candidate triples define `__FreeBSD__`, so both take that arm — the same mechanism as
 * `sysroot/headers/xlocale.h`, one layer over. musl declares `getentropy` but not `arc4random`, so
 * the translation unit does not compile.
 *
 * ⚠ THE DECLARATION IS HERE; THE DEFINITION IS NOT, and that is deliberate rather than unfinished.
 * libc++ needs the name to exist at compile time; the symbol is resolved when a title links, and
 * the right place for it is the platform runtime that already owns this kind of thing. It belongs
 * over Sony's own generator — `sceRandomGetRandomNumber`, declared in `<orbis/Random.h>` with the
 * empty argument list OpenOrbis gives every stub, whose real shape is
 * `int sceRandomGetRandomNumber(void*, size_t)`. Implementing it over musl's `getentropy` would be
 * a mistake: musl reaches `getrandom` or `/dev/urandom`, and neither exists on this kernel.
 *
 * ⚠ Until that definition exists, a title that constructs a `std::random_device` will fail to link
 * with an undefined `arc4random`. That is the correct failure — loud, at link time, naming the
 * symbol — and it is preferable to a definition that silently returns predictable numbers. ORB-32.
 */
/* ⚠ THE GUARD MACRO IS _ORBSDK_, NOT _ORBIS_COMPAT_, AND THAT IS LOAD-BEARING. The predecessor
 * overlay names its own shadowing headers `_ORBIS_COMPAT_<NAME>_H`, and it also ships a
 * <stdlib.h>. Two headers in one #include_next chain sharing a guard means the second one's body is
 * skipped entirely — including its own #include_next — so the real <stdlib.h> is never reached and
 * the failure surfaces far away as `unknown type name 'ldiv_t'` and `use of undeclared identifier
 * 'strtof'`. Cost an hour. Every header in this directory uses the _ORBSDK_ prefix for that reason.
 */
#ifndef _ORBSDK_STDLIB_H
#define _ORBSDK_STDLIB_H

#include_next <stdlib.h>

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint32_t arc4random(void);
void arc4random_buf(void* __buf, size_t __n);
uint32_t arc4random_uniform(uint32_t __upper_bound);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* _ORBSDK_STDLIB_H */

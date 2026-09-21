/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The first header of the owned sysroot, and it exists for one measured reason.
 *
 * THE DEFECT. The SDK's <math.h> is musl's, and musl's C++ branch (math.h:68-127) declares the
 * classification macros as global overloaded inline functions instead:
 *
 *     static __inline int isnormal(float);
 *     static __inline int isnormal(double);
 *     static __inline int isnormal(long double);
 *
 * and the same for signbit, fpclassify, isfinite, isinf, isnan and isunordered. Since the __math
 * refactor, libc++ puts its own versions in namespace std::__math and then hoists them to global
 * scope from its <math.h>:
 *
 *     using std::__math::isnormal;        (libcxx include/math.h:428)
 *
 * A using-declaration and an existing overload set of the same name in the same scope are a hard
 * error: "target of using declaration conflicts with declaration already in scope". Building libc++
 * 22.1.8 against the SDK's headers fails in random_shuffle.cpp and nine other translation units
 * with ten such errors. libc++ can and does #undef the C macros; it cannot remove inline functions.
 *
 * THE CORRECTION. Rename musl's overloads out of the way while its header is read, then put the
 * identifiers back so libc++'s using-declarations land in an empty scope. The renamed functions
 * remain defined and callable under their private names; nothing is lost, and <math.h> still
 * provides everything else it always did.
 *
 * ⚠ C is untouched. In C the same block is not compiled at all — musl uses real macros there, which
 * libc++ is already able to #undef — so this file passes straight through.
 *
 * ⚠ This is a shim against a header this project does not own yet. It is deleted, not ported, when
 * the sysroot carries FreeBSD 11.4's <math.h> instead of musl's. See decision-3 and ORB-11.
 */
#ifndef _ORBSDK_MATH_H
#define _ORBSDK_MATH_H

#ifdef __cplusplus

#define signbit     __orbis_musl_signbit
#define fpclassify  __orbis_musl_fpclassify
#define isfinite    __orbis_musl_isfinite
#define isinf       __orbis_musl_isinf
#define isnan       __orbis_musl_isnan
#define isnormal    __orbis_musl_isnormal
#define isunordered __orbis_musl_isunordered

#include_next <math.h>

#undef signbit
#undef fpclassify
#undef isfinite
#undef isinf
#undef isnan
#undef isnormal
#undef isunordered

#else
#include_next <math.h>
#endif /* __cplusplus */

#endif /* _ORBSDK_MATH_H */

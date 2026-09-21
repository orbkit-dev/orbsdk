/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The twelve xlocale functions this C library is missing, and only those twelve.
 *
 * ⚠ THIS FILE IS SCAFFOLDING WITH A STATED EXPIRY. It exists only while the C library underneath is
 * OpenOrbis's musl, and it is deleted rather than ported when FreeBSD's libc arrives with a real
 * xlocale (decision-4). Nothing may be learned from it, and no fact observed through it belongs in
 * abi/orbis_abi.h.
 *
 * THE DEFECT. libc++ picks its locale backend by preprocessor:
 *
 *     #elif defined(__FreeBSD__)
 *     #  include <__locale_dir/support/freebsd.h>        (locale_base_api.h:111)
 *
 * and that backend calls thirty-five `*_l` functions plus `MB_CUR_MAX_L`. Twenty-three of them are
 * defined in libc.a and twelve are not, so the build stops with about twenty errors, all inside
 * bsd_like.h.
 *
 * ⚠ BOTH CANDIDATE TRIPLES DEFINE __FreeBSD__: `x86_64-scei-ps4` predefines it as 9 and
 * `x86_64-unknown-freebsd11` as 11, and the selection above never looks at the version. So this is
 * not a cost of preferring a FreeBSD triple over Sony's — it is a cost of the platform either way,
 * and it is not an input to ORB-17.
 *
 * This is also, finally, the explanation for the SDK's own `#undef __FreeBSD__` patch in its shipped
 * libc++ `__config`. OpenOrbis hit exactly this and cut the wire rather than supply the functions,
 * which is why the Mesa fork has to add `__PS4__ || __ORBIS__` to the futex arm of
 * `src/util/futex.h` to stop `simple_mtx_t` having two different ABIs in C and C++ translation
 * units. One shim here removes the reason for both.
 *
 * WHY IGNORING THE LOCALE ARGUMENT IS CORRECT, not merely cheap. musl is a single-locale C library:
 * `newlocale` does not produce an object with different behaviour, and every function below acts as
 * the C locale whatever it is handed. Forwarding to the plain function is what the implementation
 * underneath would do anyway. It would NOT be correct against FreeBSD's libc — which is one more
 * reason this file dies with musl instead of following it.
 */
#ifndef _ORBSDK_XLOCALE_H
#define _ORBSDK_XLOCALE_H

#include <ctype.h>
#include <locale.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>
#include <wctype.h>

#ifdef __cplusplus
extern "C" {
#endif

/* FreeBSD spells the opaque type `__locale_t`; this libc provides only `locale_t`. */
typedef locale_t __locale_t;

/* The multibyte character length of a locale. Single-locale libc: it is the global one, always. */
#ifndef MB_CUR_MAX_L
#  define MB_CUR_MAX_L(loc) ((void)(loc), MB_CUR_MAX)
#endif

#define _ORBIS_XL(x) ((void)(x))

/* --- what this libc already has, and what must therefore NOT be defined here --------------------
 *
 * ⚠ MEASURED BY SYMBOL, NOT BY DECLARATION. An earlier version of this file counted twenty present and
 * fifteen missing, by checking which names the headers declare under _BSD_SOURCE. That is the wrong
 * question: musl gates declarations on feature-test macros, so the answer changes with the
 * translation unit. Mesa compiles with _GNU_SOURCE, under which musl's stdlib.h:158 declares
 * strtod_l and its two siblings, and every definition of them here became "static declaration
 * follows non-static declaration" in three translation units. The right question is what libc.a
 * DEFINES, which does not change: `llvm-nm --defined-only lib/libc.a`.
 *
 * Twenty are declared under _BSD_SOURCE and defined as weak symbols in libc.a:
 *
 *     toupper_l   tolower_l   towupper_l  towlower_l  iswctype_l
 *     iswalpha_l  iswblank_l  iswcntrl_l  iswdigit_l  iswlower_l
 *     iswprint_l  iswpunct_l  iswspace_l  iswupper_l  iswxdigit_l
 *     strcoll_l   strxfrm_l   wcscoll_l   wcsxfrm_l   strftime_l
 *
 * Adding them here is an error rather than a harmless duplicate: a `static` declaration following a
 * non-static one does not compile. If a future SDK grows one of the twelve below, that one moves
 * to this list and its definition is deleted — the symptom will be exactly this error, which is the
 * intended way to find out.
 */

/* --- locale management ---------------------------------------------------- */

static __inline struct lconv* localeconv_l(locale_t __l) { _ORBIS_XL(__l); return localeconv(); }

/* --- numeric conversion ---------------------------------------------------
 *
 * Three more are DEFINED in libc.a but declared only under _GNU_SOURCE (stdlib.h:158). They are
 * declared here, extern, with musl's own signature, so that the declaration exists in every
 * translation unit and never conflicts with musl's when _GNU_SOURCE brings that one in too. The
 * definition is musl's, not ours.
 */
float       strtof_l(const char* __restrict, char** __restrict, locale_t);
double      strtod_l(const char* __restrict, char** __restrict, locale_t);
long double strtold_l(const char* __restrict, char** __restrict, locale_t);

/* --- multibyte and wide conversion ---------------------------------------- */

static __inline wint_t btowc_l(int __c, locale_t __l) { _ORBIS_XL(__l); return btowc(__c); }
static __inline int wctob_l(wint_t __c, locale_t __l) { _ORBIS_XL(__l); return wctob(__c); }

static __inline size_t mbrlen_l(const char* __s, size_t __n, mbstate_t* __ps, locale_t __l) {
  _ORBIS_XL(__l);
  return mbrlen(__s, __n, __ps);
}
static __inline size_t
mbrtowc_l(wchar_t* __pw, const char* __s, size_t __n, mbstate_t* __ps, locale_t __l) {
  _ORBIS_XL(__l);
  return mbrtowc(__pw, __s, __n, __ps);
}
static __inline int mbtowc_l(wchar_t* __pw, const char* __s, size_t __n, locale_t __l) {
  _ORBIS_XL(__l);
  return mbtowc(__pw, __s, __n);
}
static __inline size_t
mbsrtowcs_l(wchar_t* __d, const char** __s, size_t __n, mbstate_t* __ps, locale_t __l) {
  _ORBIS_XL(__l);
  return mbsrtowcs(__d, __s, __n, __ps);
}
static __inline size_t
mbsnrtowcs_l(wchar_t* __d, const char** __s, size_t __nms, size_t __len, mbstate_t* __ps, locale_t __l) {
  _ORBIS_XL(__l);
  return mbsnrtowcs(__d, __s, __nms, __len, __ps);
}
static __inline size_t wcrtomb_l(char* __s, wchar_t __wc, mbstate_t* __ps, locale_t __l) {
  _ORBIS_XL(__l);
  return wcrtomb(__s, __wc, __ps);
}
static __inline size_t
wcsnrtombs_l(char* __d, const wchar_t** __s, size_t __nwc, size_t __len, mbstate_t* __ps, locale_t __l) {
  _ORBIS_XL(__l);
  return wcsnrtombs(__d, __s, __nwc, __len, __ps);
}

/* --- formatted output ------------------------------------------------------
 *
 * Variadic, so these forward through a va_list rather than passing arguments along. Note the
 * argument order: the locale sits between the destination and the format string, which is FreeBSD's
 * order and not the obvious one.
 */
static __inline int snprintf_l(char* __s, size_t __n, locale_t __l, const char* __f, ...) {
  va_list __ap;
  int __r;
  _ORBIS_XL(__l);
  va_start(__ap, __f);
  __r = vsnprintf(__s, __n, __f, __ap);
  va_end(__ap);
  return __r;
}
static __inline int asprintf_l(char** __s, locale_t __l, const char* __f, ...) {
  va_list __ap;
  int __r;
  _ORBIS_XL(__l);
  va_start(__ap, __f);
  __r = vasprintf(__s, __f, __ap);
  va_end(__ap);
  return __r;
}

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* _ORBSDK_XLOCALE_H */

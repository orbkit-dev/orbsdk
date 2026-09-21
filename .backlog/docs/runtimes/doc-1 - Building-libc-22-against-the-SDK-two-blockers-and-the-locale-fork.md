---
id: doc-1
title: 'Building libc++ 22 against the SDK: two blockers and the locale fork'
type: guide
created_date: '2026-09-20 21:50'
---

Status 2026-09-20: the build reaches 1832 of 1893 objects. Two defects found, one fixed, one is a
decision rather than a bug. ORB-1, gate G1.

## What works

`scripts/build-runtimes.sh` configures and builds libc++, libc++abi and libunwind from the pinned
LLVM 22.1.8 source (decision-8) against the SDK headers with the predecessor overlay ahead of them.
libc++abi and libunwind build clean. libc++ builds except for the locale backend below.

Two configuration facts that are load-bearing and were not obvious:

**`CMAKE_SYSTEM_NAME` must be FreeBSD, not Generic.** Generic tells CMake the platform cannot link
shared libraries. CMake then silently converts libunwind's unconditional
`add_library(unwind_shared SHARED)` — `libunwind/src/CMakeLists.txt:150`, where only the
`EXCLUDE_FROM_ALL` property is conditional on `LIBUNWIND_ENABLE_SHARED`, not the target itself —
into a static library, whose output name collides with `unwind_static`. ninja refuses the generator:
`multiple rules generate lib/libunwind.a`. libcxx emits the same warning for its own shared target.
Naming the platform FreeBSD keeps the shared targets shared, so excluding them from ALL is enough.

**`CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY`** is required, because there is no console here to
link and run a probe executable on.

## Blocker 1, fixed: musl's C++ math overloads

The SDK's `<math.h>` is musl's, and musl's C++ branch (`math.h:68-127`) declares the classification
macros as global overloaded inline functions:

    static __inline int isnormal(float);
    static __inline int isnormal(double);
    static __inline int isnormal(long double);

and the same for `signbit`, `fpclassify`, `isfinite`, `isinf`, `isnan`, `isunordered`. Since the
`__math` refactor, libc++ puts its own in `namespace std::__math` and hoists them:

    using std::__math::isnormal;        // libcxx include/math.h:428

A using-declaration and an existing overload set of the same name in the same scope are a hard
error. Ten errors across `random_shuffle.cpp` and nine other translation units. libc++ can `#undef`
a macro; it cannot remove an inline function.

Fixed in `sysroot/headers/math.h`: rename musl's overloads to private names while its header is
read, then restore the identifiers so libc++'s using-declarations land in an empty scope. C is
untouched — that branch is not compiled there. The shim is deleted, not ported, when the sysroot
carries FreeBSD 11.4's `<math.h>` (decision-3, ORB-11).

## Blocker 2, unresolved: the locale backend fork

libc++ chooses its locale backend by preprocessor, at `__locale_dir/locale_base_api.h:107-124`:

    #if defined(__APPLE__)      ... apple.h
    #elif defined(__FreeBSD__)  ... freebsd.h
    #elif defined(__NetBSD__)   ... netbsd.h
    ...
    #elif defined(__linux__)    ... linux.h

The triple `x86_64-pc-freebsd12-elf` defines `__FreeBSD__`, so libc++ takes the FreeBSD branch and
demands the xlocale API: `localeconv_l`, `strtof_l`, `strtod_l`, `strtold_l`, `MB_CUR_MAX_L`,
`btowc_l`, `wctob_l`, `mbtowc_l`, `mbrtowc_l`, `wcrtomb_l`, `mbsnrtowcs_l`, `wcsnrtombs_l`. The
SDK's musl ships none of them. Roughly twenty errors, all in `bsd_like.h`.

`LIBCXX_HAS_MUSL_LIBC=ON` does not help: it sets `_LIBCPP_HAS_MUSL_LIBC` in `__config_site`, which
that selection block never consults.

**This is what the SDK's `#undef __FreeBSD__` patch in its shipped `__config` was for.** The
predecessor tree recorded that patch as a curiosity and worked around its consequences — it is why
`src/util/futex.h` in the Mesa fork has to add `__PS4__ || __ORBIS__` to the futex arm, because the
`#undef` gives `simple_mtx_t` two different ABIs in C and C++ translation units. The cause is now
understood: it was never about FreeBSD-ness in general, it was about this one backend selection.

`random.cpp` additionally wants `arc4random`, which the SDK does not declare. Same family of
problem, smaller.

### The three ways out

1. **Keep the FreeBSD triple and supply xlocale.** Thin wrappers that ignore the locale argument and
   call the plain function, in our own header set. Perhaps 150 lines. Honest while the C library is
   musl and single-locale, and it disappears for free under decision-4, since FreeBSD's libc has real
   xlocale. Keeps one consistent set of predefined macros across C and C++.
2. **Build the runtimes with `-U__FreeBSD__`.** What OpenOrbis effectively did, one layer up. Cheap,
   and it reintroduces exactly the C/C++ ABI split that the Mesa fork already pays for. Rejected
   unless 1 turns out to be much larger than it looks.
3. **Change the triple now.** ORB-17 is the decision that would settle this, and it is blocked on M1
   and M2. Doing it here would make a failure ambiguous and pre-empt a decision with a stated gate.

Recommendation: option 1. It is additive, it is deleted rather than migrated later, and it is the
only one of the three that does not trade a known defect for a different known defect.

---
id: doc-1
title: 'Building libc++ 22 against the SDK: two blockers and the locale fork'
type: guide
created_date: '2026-09-20 21:50'
updated_date: '2026-09-23 10:08'
---
ORB-1, gate G1. **Both are closed.** libc++, libc++abi and libunwind build clean from the pinned LLVM 22.1.8 source (decision-8), and `scripts/build-runtimes.sh` builds them against the assembled sysroot, not against the SDK's headers — its musl has not been on the path since ORB-18. What is left here is the two configuration facts that are still load-bearing, and the cause the two blockers uncovered, which outlived them.

## Two configuration facts

**`CMAKE_SYSTEM_NAME` must be FreeBSD, not Generic.** Generic tells CMake the platform cannot link
shared libraries. CMake then silently converts libunwind's unconditional
`add_library(unwind_shared SHARED)` — `libunwind/src/CMakeLists.txt:150`, where only the
`EXCLUDE_FROM_ALL` property is conditional on `LIBUNWIND_ENABLE_SHARED`, not the target itself —
into a static library, whose output name collides with `unwind_static`. ninja refuses the generator:
`multiple rules generate lib/libunwind.a`. libcxx emits the same warning for its own shared target.
Naming the platform FreeBSD keeps the shared targets shared, so excluding them from ALL is enough.
It is also simply true: the kernel is FreeBSD.

**`CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY`** is required, because there is no console here to
link and run a probe executable on.

## The locale backend, and why Mesa's futex.h is the way it is

libc++ chooses its locale backend by preprocessor, at `__locale_dir/locale_base_api.h:111`:

    #if defined(__APPLE__)      ... apple.h
    #elif defined(__FreeBSD__)  ... freebsd.h
    ...
    #elif defined(__linux__)    ... linux.h

Any FreeBSD triple takes the FreeBSD branch and demands the xlocale API: `localeconv_l`, `strtof_l`,
`strtod_l`, `strtold_l`, `MB_CUR_MAX_L`, `btowc_l`, `wctob_l`, `mbtowc_l`, `mbrtowc_l`, `wcrtomb_l`,
`mbsnrtowcs_l`, `wcsnrtombs_l`. `LIBCXX_HAS_MUSL_LIBC=ON` does not help: it sets
`_LIBCPP_HAS_MUSL_LIBC` in `__config_site`, which that selection block never consults. Against the
SDK's musl this was roughly twenty errors in `bsd_like.h`, and it was the last thing standing between
G1 and a complete libc++.

**This is what the SDK's `#undef __FreeBSD__` patch in its shipped `__config` was for.** The
predecessor tree recorded that patch as a curiosity and worked around its consequences: it is why
`src/util/futex.h` in the Mesa fork adds `__PS4__ || __ORBIS__` to the futex arm, because the `#undef`
gives `simple_mtx_t` two different ABIs in C and C++ translation units. It was never about
FreeBSD-ness in general — it was about this one backend selection.

Settled by the C library rather than by a shim: FreeBSD's libc has real xlocale, and
`build-runtimes.sh` configures `LIBCXX_HAS_MUSL_LIBC=OFF` on `x86_64-unknown-freebsd11`
(decision-15, ORB-17) with no `#undef` anywhere. Verified 2026-09-23: all eleven `*_l` functions above
are defined in `build/sysroot/usr/lib/libc.a`, and orbsdk's own `__config_site` mentions FreeBSD
nowhere. Nothing in orbsdk needs the workaround; Mesa's `futex.h` arm is now belt-and-braces there.

`random.cpp`'s `arc4random` was the same family of problem, smaller. FreeBSD's libc defines it, and
liborbis defines it again over Sony's generator (ORB-32).

## History: the two blockers of 2026-09-20

At the time this was written the build reached 1832 of 1893 objects, against the SDK's headers with
the predecessor overlay ahead of them.

**Blocker 1, musl's C++ math overloads — fixed, then deleted.** The SDK's `<math.h>` was musl's, and
musl's C++ branch (`math.h:68-127`) declared the classification macros as global overloaded inline
functions — `isnormal`, `signbit`, `fpclassify`, `isfinite`, `isinf`, `isnan`, `isunordered`, three
overloads each. Since the `__math` refactor libc++ puts its own in `namespace std::__math` and hoists
them (`using std::__math::isnormal;`, libcxx `include/math.h:428`); a using-declaration and an existing
overload set of the same name in the same scope are a hard error. Ten errors across
`random_shuffle.cpp` and nine other translation units. libc++ can `#undef` a macro; it cannot remove an
inline function. `sysroot/headers/math.h` renamed musl's overloads to private names while its header
was read, then restored the identifiers so libc++'s using-declarations landed in an empty scope. It
was written to be deleted rather than ported when the sysroot carried FreeBSD's `<math.h>`
(decision-3), and ORB-18 deleted it.

**Blocker 2 was the locale backend above.** Three ways out were weighed: supply thin xlocale wrappers
that ignore the locale argument (~150 lines, honest while the C library is single-locale musl, and
free to delete under decision-4); build the runtimes with `-U__FreeBSD__`, which is what OpenOrbis
effectively did and which reintroduces exactly the C/C++ ABI split the Mesa fork already pays for;
or change the triple, which was ORB-17's decision to make and was then blocked on M1 and M2. The
recommendation was the wrappers, on the grounds that they were additive and were the only option that
did not trade a known defect for a different one. decision-4 and ORB-18 made them unnecessary before
they were written.

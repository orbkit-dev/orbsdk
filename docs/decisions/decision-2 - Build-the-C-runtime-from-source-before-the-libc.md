---
id: decision-2
title: 'Build the C++ runtime from source, before the libc'
date: '2026-09-20 21:12'
status: accepted
---

## Context

The SDK ships a prebuilt libc++ 11 (`_LIBCPP_VERSION 11000`, December 2021) with `#undef __FreeBSD__`
patched into its `__config`, and it is being compiled against by clang 18 through 23. Because it was
built against OpenOrbis's musl headers, it has baked in: the `st_size` offset from a 32-bit `mode_t`
layout, the Linux `ETIMEDOUT` value 110 where this kernel returns 60, and a 40-byte
`pthread_mutex_t`.

Those three facts are the direct cause of three separate pieces of machinery in the overlay: the four
`stat` interposers, the rebuilt `std::condition_variable`, and the `orbis_compat_verify()` size pin.
A fourth follows from the age rather than the headers: `<concepts>` in libc++ 11 is a synopsis-only
stub, which is why OpenGothic carries `ps4/cxx20shim/`. That directory's own comment says the fix is
a newer libc++ in the SDK, "which is not ours to ship".

That sentence is the one this decision rejects. OpenOrbis build libc++ in their own CI with
`-DLIBCXX_HAS_MUSL_LIBC=1`, `-DCMAKE_SYSROOT=<toolchain>` and `-D_LIBUNWIND_IS_BAREMETAL=1`. Nothing
prevents us from doing the same.

## Decision

Build libc++, libc++abi and libunwind from LLVM source at a pinned release, against headers we
control, and do it **before** any libc work.

**Gate G1 passed** (ORB-1). The sysroot's C++ runtime is built from the `llvm.lock` source tarball,
currently LLVM 22.1.8, and all four pieces of machinery below are gone — including OpenGothic's
`ps4/cxx20shim/`, deleted rather than switched off. The condition this decision carried ("if it fails,
stop and diagnose before Phase 1") is discharged; Phase 1 ran and closed on [[decision-22]].

## Consequences

- Four pieces of machinery are deleted at once: the `stat` interposers, the `condition_variable`
  rebuild, the mutex size pin and the C++20 shim.
- `mode_t` can be 16-bit in the header, `ETIMEDOUT` can be 60, `pthread_mutex_t` can be a pointer,
  `__config` no longer needs `#undef __FreeBSD__`, and C++20 and later become available to ports.
- The overlay stops being "corrections by interposition" and becomes "a header set plus a libc++
  build" — which is the shape a sysroot already has. The later libc swap then replaces one package
  inside a layout that exists, rather than inventing the layout.
- This is deliberately the cheapest possible test of [[decision-1]]: estimated at about a week, and it
  requires no libc decision. That is why it is gate G1 and why it goes first.
- Requires [[decision-8]], since "a pinned release" is only meaningful if the compiler version is
  pinned too.
- **What would reverse this**: an official LLVM release with these three libraries for FreeBSD 11, or a program that needs
  another C++ library.

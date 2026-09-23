---
id: decision-3
title: 'Pin headers to FreeBSD 11.4, before ino64'
date: '2026-09-20 21:12'
status: accepted
---

## Context

The console runs a FreeBSD 9 kernel, and the struct layouts that cross the kernel boundary are that
kernel's. The 64-bit inode change that reshaped `stat` and `dirent` landed in FreeBSD 12.0, so any
plan that uses real FreeBSD headers must pin to 11.x or earlier or it reintroduces the exact shear it
set out to remove.

FreeBSD 11.4 is the last release with the 9.x `stat`, `dirent` and `kevent` layouts and a libc modern
enough to be worth having: C11 `<threads.h>`, `getentropy`, xlocale, thread-safe `localtime_r`,
`reallocarray`, `explicit_bzero`.

The measurement already exists for the decisive case. Under the PS4 triple against OpenOrbis's musl
headers, `mode_t` is `unsigned int` and the layout is `st_mode@8, st_nlink@12, st_uid@16, st_size@80`,
sizeof 128. FreeBSD 9 has a 16-bit `mode_t` and `st_nlink@10, st_uid@12, st_size@72`. One typedef
explains every field offset difference.

## Decision

Pin the header set to FreeBSD 11.4. Where a FreeBSD 11 header disagrees with what libkernel actually
writes, the kernel wins and the header is patched with a comment citing the measurement that decided
it.

Assert the twelve structs that cross the kernel boundary — `stat`, `dirent`, `sigaction`, `stack_t`,
`sigset_t`, `timespec`, `timeval`, `sockaddr`, `kevent`, `rusage`, `iovec`, `pollfd` — in a file that
every SDK build compiles.

## Consequences

- Every upstream project's FreeBSD arm becomes correct as written, instead of correct-looking and
  wrong at four field offsets.
- `sys/param.h` will say 11 while the kernel is 9. That is deliberate: consistency between the
  compiler macro and the header set matters more than the kernel's true age, and `__ORBIS__` is the
  honest platform predicate. See [[decision-5]].
- A drifting header fails the build rather than a user (ORB-3, ORB-9).
  ⚠ **Ten of the twelve, not twelve.** `abi/orbis_abi.h` asserts `stat`, `sigaction`, `stack_t`,
  `sigset_t`, `timespec`, `timeval`, `sockaddr`, `rusage`, `iovec` and `pollfd`. `struct dirent` has no
  assertion at all, and `struct kevent` has only the size constant `ORBIS_ABI_KEVENT_SIZE = 32` with
  nothing checking it — and `dirent` is one of the two structs ino64 reshaped, which is the whole reason
  for the pin. Closing that is code, not prose.
- Upgrading past FreeBSD 11 is not a maintenance task to be done later. It would reintroduce ino64.
  This pin is permanent for as long as the console is.

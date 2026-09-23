---
id: decision-4
title: 'FreeBSD libc top half over libkernel, with libSceLibcInternal as the fallback'
date: '2026-09-20 21:12'
status: accepted
---

## ⚠ The title's fallback is spent; the choice is not

The C library **is** the FreeBSD 11-stable `lib/libc` top half over libkernel (option C.1), and that
half of this decision is in force and now irreversible. The fallback named in the title — option C.2, a
shim over Sony's `libSceLibcInternal` — was **not taken**: gate G2 closed on C.1 on 2026-09-22, one day
to a booting hello and two to a playable game against the 2–4 month estimate below. A reader who came
here looking for "switch to C.2 if it stalls" wants [[decision-22]], which also enumerates the
Dinkumware gaps a shim would have had to fill, as the record of what was declined.

## Context

libkernel exports 150 bare `pthread_*` names beside 133 `scePthread*` ones, plus `__error`,
`_umtx_op`, `__tls_get_addr`, `mmap`, `open`, `kevent`, `sigaction`, `clock_gettime` and much more.
It does not export `syscall`, and the syscall instruction may only be issued from libkernel's own
text. Every libc for this platform therefore bottoms out in libkernel's exports.

More precisely: **libkernel is FreeBSD's libc bottom half fused with libthr.** It owns the thread
control block; Sony's loader sets `%fs`.

That is what makes musl the wrong shape here. musl's `struct pthread` *is* the TCB, and its `errno`,
locale, cancellation, stdio locks and `pthread_self()` all read fields of it. OpenOrbis got away with
reading `%fs:0` and treating it as a musl `struct pthread` only because they never touch a field that
matters — undefined behaviour they have been lucky with, and 85 zero-byte override files in
`src/thread/ps4/` are the evidence of how much had to be hollowed out.

FreeBSD's libc is designed not to own the TCB: threading belongs to libthr, `errno` is `(*__error())`,
stdio locking goes through weak `_pthread_mutex_lock` references, and `__isthreaded` gates the fast
path. Putting a FreeBSD libc top half on libkernel is not a port. It is reassembly.

Option C.2, Sony's own `libSceLibcInternal`, is real and proven one org over by
`ps5-payload-dev/sdk`. It is Dinkumware, old-ABI `std::`, with zero `std::__1` symbols, so it can
never be the C++ library — but it can be the C library.

## Decision

The C library is the FreeBSD 11-stable `lib/libc` top half over libkernel's exports (option C.1).

If the build-system extraction stalls for three months on tedium rather than a technical obstacle,
switch to option C.2, a shim over `libSceLibcInternal`. The sysroot layout does not change; only the
libc package does. That is gate G2 (ORB-20) — closed on C.1; see the note at the top.

## Consequences

- Rejected: musl done properly (second choice; same syscall-layer cost plus a full audit of every
  internal `struct pthread`, `__lock`, `__wait` and `__futexwait` use, after which musl's `pthread.h`
  is gone anyway); picolibc and newlib (built for kernels with no VFS — this one has a VFS, sockets,
  signals, dirents and a real `mmap`; no locale, regex, iconv or `getaddrinfo`); llvm-libc (not in
  2026 — threads are Linux-futex-only, POSIX coverage is incomplete, and there is no non-Linux OS
  layer beyond baremetal and GPU; revisit at ORB-27); cosmopolitan (raw syscalls, forbidden here).
- Interposers die natively rather than being deleted: the direct-memory allocator page source, cwd
  tracking, resolver init over `sceNetGetDnsInfo`, klog and `/data` stdio via `funopen`, timers over
  `ktimer_*`, `clock_gettime` over the process counter, the raised default thread stack (ORB-19).
- The cost was expected to be real and without precedent: roughly 1000 files, bmake `.include` lists to
  meson, and nobody has meson-ified FreeBSD libc standalone. **Estimate 2–4 months to a booting hello.**
  Kept as written, because the gap between it and the day it took is what [[decision-22]] weighs.
- **This decision becomes irreversible once ports are published against it**, because the C ABI of
  `FILE`, `locale_t` and `jmp_buf` sizes leaks into every static library in the binary cache. It is
  therefore taken again, for real, after C.1 bring-up reaches hello-world (ORB-20) — which is
  [[decision-22]].
- If the triple decision had landed on 16-bit `wchar_t`, C.2 would have become the natural choice and
  this would be revisited. It landed on 32-bit ([[decision-15]], ORB-17, doc-7) and [[decision-22]] made
  that unconditional, so this condition is spent in the same direction as the fallback.

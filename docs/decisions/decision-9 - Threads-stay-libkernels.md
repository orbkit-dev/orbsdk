---
id: decision-9
title: Threads stay libkernel's
date: '2026-09-20 21:12'
status: accepted
---

## Context

Sony's loader sets `%fs`. `__tls_get_addr`, `amd64_set_fsbase` and `sysarch` are libkernel exports,
`pthread_create` is libkernel's, and libkernel exports 150 bare `pthread_*` names. OpenOrbis's musl
fork carries 85 zero-byte override files under `src/thread/ps4/`, and `lib/libpthread.a` is an 8-byte
empty archive: threads were hollowed out and handed to libkernel, because there was no alternative.

The one thing our overlay adds on top is a measured policy, not a mechanism: `pthread_create` is
interposed to raise the default stack from 64 KiB to the main thread's 2 MiB, read at runtime, calling
`scePthreadCreate` directly to avoid recursion, and handing the original attributes through untouched
if any step fails.

## Decision

Threads stay libkernel's. Use FreeBSD's opaque pthread types so libkernel accepts them. Write no
wrapper layer, with one exception: the measured default stack size policy, which moves from an
interposer into the libc where it belongs.

## Consequences

- This is the fact that decides [[decision-4]]. A libc whose `struct pthread` is the TCB cannot own
  threads here; FreeBSD's libc is built to not own them.
- The four pthread attribute types that musl declares smaller than Sony writes stop being a
  correction, because the header set is ours ([[decision-3]]).
- `_umtx_op` remains open: syscall 454 answers ENOSYS, libkernel exports a working `_umtx_op`, and the
  A/B on the CTS gave 49/49 with our 64-bucket pthread implementation against 15 tests aborted with
  libkernel's. The mechanism behind that is not established and the measurement stands until it is.
  Both answers are reachable in the tree: `sysroot/headers/orbis_umtx.h` is the bucket implementation and
  is `static inline`, so it shadows libkernel's export for every translation unit that includes it
  (`-DORBIS_UMTX_LIBKERNEL=1` reaches Sony's instead), while the libc's syscall seam routes `_umtx_op`
  to libkernel's export for everything that does not. ORB-35 is where the CTS decides.
- Anything that needs the TCB layout is a measurement, not an assumption (ORB-9).
- **What would reverse this**: nothing short of libkernel ceasing to own the TCB, which is Sony's
  loader's doing and not reachable from here. A wrapper layer would be reopened only by a measurement
  showing libkernel's pthreads wrong in a way FreeBSD's types cannot express.

---
id: decision-19
title: >-
  jemalloc is the allocator, with the kernel's page size and overcommit compiled
  in
date: '2026-09-22 18:30'
status: accepted
---
## Context

FreeBSD 11's `lib/libc` allocator is jemalloc 4.2.1, in `contrib/jemalloc`, wired to the libc through
`stdlib/jemalloc/Makefile.inc`. orbsdk also had a working allocator of its own: the musl oldmalloc that
ORB-50 fixed (`runtime/libc-fixes/src/orbis_malloc.c`, doc-11), with the upstream heap-expansion race
and the missing lock repaired.

**Rejected: keep the fixed oldmalloc.** That means carrying a second allocator beside the libc it no
longer belongs to, with per-bin global locks, on a console whose first genuinely multithreaded workload
(the Vulkan CTS) is what exposed its defects in the first place. jemalloc is what every other FreeBSD 11
program runs on, it scales per thread through its tcache and arenas, and its hooks are where the
direct-memory page source belongs.

Two facts about this kernel are compiled into jemalloc's generated header, both measured on the console
(2026-09-22, ORB-31 and ORB-57):

- **The page is 16 KiB.** `LG_PAGE` is 12 in the header FreeBSD's configure script wrote. With 12,
  chunks map correctly but runs are committed in 4 KiB pieces, and every `malloc` returns NULL with
  ENOMEM while the allocator reports itself initialised.
- **There is no `vm.overcommit` sysctl.** libkernel answers ENOENT, and jemalloc reads that failure as
  "no overcommit": it then maps chunks `PROT_NONE` and commits pieces of them. The commit itself works
  here, but there is nothing to gain from it.

`_pthread_mutex_init_calloc_cb`, which jemalloc uses so that a libc allocating inside
`pthread_mutex_init` cannot recurse, is libthr's. libkernel does not export it, and FreeBSD's libc
stand-in returns success without initialising anything.

## Decision

The allocator is jemalloc, from the pinned FreeBSD source, with `LG_PAGE` 14 and without
`JEMALLOC_SYSCTL_VM_OVERCOMMIT` (`runtime/libc/patches/0002-jemalloc-page-and-overcommit.patch`).
`_pthread_mutex_init_calloc_cb` is orbsdk's, forwarding to libkernel's `pthread_mutex_init`
(`runtime/libc/src/orbis_libc_thr.c`).

The direct-memory page source goes in **at page granularity, not chunk**: three weak references in
`contrib/jemalloc/src/pages.c` (`runtime/libc/patches/0004-jemalloc-page-hooks.patch`), provided by
`runtime/libc-fixes/src/orbis_mmap.cpp` (ORB-59). The chunk hooks were the wrong layer here because
`chunk_dalloc_wrapper`'s path is dead while `JEMALLOC_MUNMAP` is defined and `chunk_dalloc_mmap`
returns first.

⚠ **A page hook with nothing to decommit must report failure, not success.** Reporting success for a
decommit is what stopped `calloc` zeroing (ORB-63, ORB-68): jemalloc then trusts the run to come back
untouched instead of purging and zeroing it on reuse. This is the reason the chunk/page distinction was
not academic.

The fixed oldmalloc is gone rather than kept unused: ORB-58 deleted
`runtime/libc-fixes/src/orbis_malloc.c`, so the path named in the Context survives only in git history —
the commit that moved the runtimes onto the FreeBSD libc. doc-11's "What the FreeBSD libc took over"
lists it with the other six members that went the same day.

## Consequences

- A `malloc` that works across threads: 8 threads × 20000 rounds with allocations up to 3 MiB, on the
  console, in `tests/libc/hello`.
- jemalloc maps in 2 MiB chunks and keeps them mapped, and those chunks come out of direct memory
  through its own hooks rather than an interposer.
- Every loadable module (`.prx`) carries its own copy of the libc, so each has its own jemalloc and its
  own heap; memory allocated in one module cannot be freed in another. That was true of musl here too
  (ORB-42.3), and it is what a shared libc would fix (ORB-28) — now unblocked rather than impossible,
  because an eboot can publish an export library and the loader binds a module to it ([[decision-23]]).
- jemalloc's `tsd` was initial-exec TLS until 2026-12-31. That is fine in an executable, and in a module it was the thing
  that broke: linked `-pie`, `__je_tsd_tls` resolved to local-exec and a loaded module's allocator state
  landed inside the *executable's* static TLS block. A module is `-shared -Bsymbolic` now and its `tsd`
  reaches the loader's DTV through libkernel's `__tls_get_addr`; measured on the console, `malloc` from
  a module works in a thread that existed before the load, and does not recurse. [[decision-24]] is the
  record.
- **Revisit only with a measurement**: `mallctl` statistics, or a case where the 2 MiB chunk granularity
  costs more than the flexible memory budget allows.

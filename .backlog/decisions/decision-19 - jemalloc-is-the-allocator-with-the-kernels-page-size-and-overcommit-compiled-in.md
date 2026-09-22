---
id: decision-19
title: >-
  jemalloc is the allocator, with the kernel's page size and overcommit compiled
  in
date: '2026-09-22 18:30'
status: accepted
---
## Context

FreeBSD 11's `lib/libc` allocator is jemalloc 4.2.1, in `contrib/jemalloc`, wired to the libc through `stdlib/jemalloc/Makefile.inc`. orbsdk also has a working allocator of its own: the musl oldmalloc that ORB-50 fixed (`runtime/libc-fixes/src/orbis_malloc.c`, doc-11), with the upstream heap-expansion race and the missing lock repaired.

Keeping oldmalloc would mean carrying a second allocator beside the libc it no longer belongs to, with per-bin global locks, on a console whose first genuinely multithreaded workload (the Vulkan CTS) is what exposed its defects. jemalloc is what every other FreeBSD 11 program runs on, it scales per thread through its tcache and arenas, and its chunk hooks are where ORB-19's direct-memory page source belongs.

Two facts about this kernel are compiled into jemalloc's generated header, and both were measured on the console (2026-09-22, ORB-57):

- **The page is 16 KiB.** `LG_PAGE` is 12 in the header FreeBSD's configure script wrote. With 12, chunks map correctly but runs are committed in 4 KiB pieces, and every `malloc` returns NULL with ENOMEM while the allocator reports itself initialised.
- **There is no `vm.overcommit` sysctl.** libkernel answers ENOENT, and jemalloc reads that failure as "no overcommit": it then maps chunks `PROT_NONE` and commits pieces of them. The commit itself works here, but there is nothing to gain from it.

`_pthread_mutex_init_calloc_cb`, which jemalloc uses so that a libc allocating inside `pthread_mutex_init` cannot recurse, is libthr's. libkernel does not export it, and FreeBSD's libc stand-in returns success without initialising anything.

## Decision

The allocator is jemalloc, from the pinned FreeBSD source, with `LG_PAGE` 14 and without `JEMALLOC_SYSCTL_VM_OVERCOMMIT` (`runtime/libc/patches/0002-jemalloc-page-and-overcommit.patch`). `_pthread_mutex_init_calloc_cb` is orbsdk's, forwarding to libkernel's `pthread_mutex_init` (`runtime/libc/src/orbis_libc_thr.c`).

The fixed oldmalloc stays where it is, unused, and goes with the rest of the musl overlay (ORB-19).

## Consequences

- A `malloc` that works across threads: 8 threads × 20000 rounds with allocations up to 3 MiB, on the console, in `tests/libc/hello`.
- jemalloc maps in 2 MiB chunks and keeps them mapped. The allocator's page source is where ORB-19 puts direct memory, through jemalloc's chunk hooks rather than an interposer.
- Every loadable module (`.prx`) carries its own copy of the libc, so each has its own jemalloc and its own heap; memory allocated in one module cannot be freed in another. That was true of musl here too (ORB-42.3), and it is what a shared libc would fix (ORB-28).
- jemalloc's `tsd` is initial-exec TLS. That is fine in an executable and is another thing to check when a module allocates (ORB-58).
- Revisit only with a measurement: `mallctl` statistics, or a case where the 2 MiB chunk granularity costs more than the flexible memory budget allows.

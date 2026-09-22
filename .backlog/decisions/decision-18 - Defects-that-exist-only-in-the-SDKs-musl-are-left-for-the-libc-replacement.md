---
id: decision-18
title: Defects that exist only in the SDK's musl are left for the libc replacement
date: '2026-09-22 10:19'
status: accepted
---

## Context

orbsdk still links the SDK's libc.a, a musl 1.1.2x built for Linux with 16-bit wchar_t. ORB-18
replaces it with FreeBSD 11-stable libc over libkernel, and ORB-19 moves the remaining corrections
into that libc. Each correction in runtime/libc-fixes (doc-11) is one of two things:

- **a defect of the SDK's musl**, which disappears with it: the malloc race and the lock-skip flag
  (`orbis_malloc`, `threads_minus_1`, ORB-50), 16-bit wide characters (`orbis_wchar32`, libc16),
  Linux signal values (`orbis_signal`), Linux clock ids (`orbis_clock`), Linux `struct stat` and
  `__map_file` (doc-6), the broken `abort.lo`, `realpath` through `/proc` (ORB-49), and stdio
  `FILE` locks that are never enabled (`__lockfile` reads a tid from `%fs:0x38`);
- **a fact of the platform**, which any libc has to meet: flexible memory is ~330 MB and direct memory
  several GB (`orbis_mmap`), libkernel's 64 KiB default thread stack and per-thread alternate stacks
  (`orbis_thread`), no working directory (`orbis_paths`), the two-pool OOM report (`orbis_mem`),
  execinfo and the crash handlers.

`orbis_sigev` is undecided: musl's SIGEV_THREAD hangs on this kernel, and whether FreeBSD librt's
SIGEV_THREAD_ID path works is not measured.

## Decision

A defect that exists only in the SDK's musl is not fixed in orbsdk unless it blocks work that is
running now. It is recorded against ORB-18 and closes when the libc is replaced. A platform fact is
fixed properly, in a form ORB-19 can move into the libc.

## Consequences

- ORB-49 (realpath) waits for ORB-18 instead of getting a transitional member.
- No task for stdio `FILE` locking: FreeBSD's stdio locks through pthread, which is libkernel's
  (decision-9). Until then, two threads writing one `FILE` can corrupt it; a program that logs from
  several threads formats into its own buffer and calls `write` (as VK-GL-CTS's klog sink does).
- ORB-50's fixes stay: they unblocked the CTS, and they go with musl.
- ORB-18 and ORB-20 (gate G2) are the priority, since they retire this whole class at once.

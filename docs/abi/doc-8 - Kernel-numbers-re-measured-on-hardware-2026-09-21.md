---
id: doc-8
title: 'Kernel numbers re-measured on hardware, 2026-09-21'
type: specification
created_date: '2026-09-21 10:30'
updated_date: '2026-09-23 09:52'
---
Until 2026-09-21 most `[KERNEL]` numbers in `abi/orbis_abi.h` were only as good as the predecessor
overlay's measurements. This is the record of the run that measured them again: `tests/g1-smoke` on a
console running the orbsdk narrow ABI, `x86_64-unknown-freebsd11` triple. Logs, all in `abi/measure/`
and all `-2026-09-21.klog`: `g1-smoke-measure-` (v2), `g1-smoke-page-` (v3), `g1-smoke-structs-`,
`g1-smoke-signum-`, `g1-smoke-how-`, `g1-smoke-dmem-`. Each constant's probe and log line is tabulated
in `abi/measure/README.md`; each value is a `static_assert` in `abi/orbis_abi.h`.

Re-checked 2026-09-23: every number below still holds against those logs and the assembled sysroot,
`abi/check.sh` passes, and the header-era statements ORB-34, ORB-44 and ORB-58 have since closed are
marked *closed* where they appear.

## What the predecessor had right

| number | measured | how |
|---|---|---|
| main thread stack 2 MiB | 2097152 | `pthread_attr_init`, then `pthread_attr_get_np(pthread_self())` |
| clock ids | wall 300 ms (150 ms spin, then 150 ms sleep): id0 300, id1 150 (149 in v2), id2 150, id4 300 | `sceKernelClockGettime`, timed against `sceKernelGetProcessTimeCounter` |
| `stack_t` order sp, size, flags | readback `[8]=0x10000 [16]=0` | the libkernel `sigaltstack`, called raw with a FreeBSD-ordered buffer |
| `SS_DISABLE` 4 | read back as 0x4 | same |
| `SA_SIGINFO` 0x40 | handler received a siginfo | `sigaction` + `SIGUSR1` |
| `MAP_PRIVATE\|MAP_ANON` 0x1002 | rc 0, writable. Linux's 0x22 gives 0x80020009 (EBADF) | `sceKernelMmap` |
| `st_blocks` @0x50, 512-byte units | 4096-byte file = 8 blocks, 8192-byte dir = 16 blocks | raw stat buffer |

id 4 follows wall time, so it is CLOCK_MONOTONIC. id 1 stops while the thread sleeps, so it is CPU time,
not a monotonic clock — the defect behind the 14.96% `steady_clock` measurement. ⚠ The probe cannot tell
id 1 (VIRTUAL, user time) from id 2 (PROF, user + system): the spin loop makes no system calls. Only
id 4 was newly asserted.

## Two things the predecessor had wrong

**`PTHREAD_STACK_MIN` is not 2048.** `pthread_attr_setstacksize` returns EINVAL for 1024, 2048, 4096,
4097, 8192, 12288 and 16383; the first size it accepts is 16384. So the idiom
`pthread_attr_setstacksize(&a, PTHREAD_STACK_MIN)` failed on this console. The predecessor's 2048 was
the value of the macro and was never passed to the kernel. The real minimum equals the page size, which
is probably not a coincidence. *Closed:* `sysroot/patches/freebsd/0002` sets it to 16384 (ORB-44), and
the 2026-09-22 night run confirms the idiom works (`stack_min PTHREAD_STACK_MIN 16384: setstacksize
rc 0, create rc 0, ran 1`).

**The page is 16 KiB, and the kernel enforces it.** `getpagesize()` and `sysconf(_SC_PAGESIZE)` both
return 16384 — which alone proves nothing, since both could be the C library reporting its own number.
The decisive test protected `[+4K, +8K)` of a fresh mapping read-only (`sceKernelMprotect` returned 0)
then wrote at `+8K`. With 4 KiB pages that write lands on a different page and succeeds; on the console
it faulted, so the kernel had rounded the range out to the whole 16 KiB page.

⚠ **`mprotect` returning 0 on a 4 KiB range is therefore not evidence of 4 KiB pages.** The kernel
silently rounds out instead of refusing. What follows:

- The 16 KiB musl rounded to was correct; it moves from `[LIBC]` to `[KERNEL]` as
  `ORBIS_ABI_PAGE_SIZE`. *Closed:* `sysroot/patches/freebsd/0001` sets amd64's `PAGE_SHIFT` to 14
  (ORB-31) and the FreeBSD libc answers `getpagesize()` from libkernel.
- `mprotect` on a sub-page range protects the whole 16 KiB page around it, neighbours included. A 4 KiB
  guard page protects 16 KiB.
- Mesa does not hardcode 4096: `ac_orbis_drm.c:orbis_page_size()` asks `getpagesize()` and gets 16384.
  An old note in `orbis_abi.h` said otherwise and was stale.

## Structs libkernel writes (ORB-9)

`tests/g1-smoke/measure_structs.cpp`. Each probe fills a buffer with `0xAA`, calls libkernel's own
symbol through an `orbsdk_raw_` name, and reads back what was written; no header in the include path
takes part. "header" below is the musl that was in the include path then.

| struct | kernel | header then | verdict |
|---|---|---|---|
| `sigaction` | 32 B, `sa_flags` @8, `sa_mask` @12 | same | agree |
| `sigset_t` | 16 B written | 16 | agree |
| `rusage` | 144 B written, `ru_stime` @16, `ru_maxrss` @32 | 272 B, same offsets | harmless then — musl added a reserved tail. FreeBSD's is 144, so they agree now, asserted |
| `timeval`, `timespec` | 16 B each | 16 | agree |
| `pollfd` | 8-byte stride, `revents` @6 | same | agree |
| `iovec` | base @0, len @8 | same | agree |
| `kevent` | 32-byte stride (2nd event at @32, nothing written past 64) | none in the SDK | FreeBSD 11's, without the `ext[4]` 12 added. The sysroot's own `sys/event.h` is 32 too, measured 2026-09-23 |
| `sockaddr` | byte 0 `sa_len` = 16, byte 1 family | family @1, 1 byte | agree. ⚠ A Linux-shaped bind fails EAFNOSUPPORT (47) |

Also confirmed by the same probes:

- **`SA_ONSTACK` 0x1**: a handler installed with it ran with its sp inside the `sigaltstack` range.
- **libkernel's `_umtx_op` is a working compare-and-wait.** A WAIT on a word that does not hold the
  expected value returns 0 at once; a WAIT on a matching word with a 150 ms relative timeout returns -1
  with errno 60 after 150 ms; a WAKE lets a waiter with a 2 s deadline return 0 after 50 ms, at the
  moment of the wake. The predecessor's measurement was right.

## The signal numbers are Linux's in the header and FreeBSD's in the kernel

The largest defect found. The SDK's `<bits/signal.h>` numbered signals like Linux (`SIGBUS` 7,
`SIGUSR1` 10, `SIGUSR2` 12, `SIGCHLD` 17, `SIGSTOP` 19, `SIGIO` 29, `SIGSYS` 31); the kernel numbers
them like FreeBSD. Two pieces of evidence, both decided by the kernel rather than by our own numbers:

- `sigaction` refuses 9 and 17 with EINVAL and accepts 19. FreeBSD's uncatchable pair is SIGKILL 9 and
  SIGSTOP 17; Linux's is 9 and 19.
- The kernel's crash report for the normal exit reads `signal: 12 (SIGSYS)`. 12 is SIGSYS in FreeBSD
  and SIGUSR2 in Linux.

⚠ An earlier probe installed a handler for *the header's* SIGUSR2 and sent *the header's* SIGUSR2, and
it worked. That agrees with itself under any numbering, so it proved nothing.

What code built on the SDK headers got — *closed by ORB-34 and ORB-58; FreeBSD's `signal.h` is the
kernel's and every number is asserted:*

| the header's name | its number | what the kernel does with that number |
|---|---|---|
| `SIGBUS` | 7 | SIGEMT. A SIGBUS handler never runs. |
| `SIGUSR1` | 10 | SIGBUS. `kill(pid, SIGUSR1)` kills the process. |
| `SIGUSR2` | 12 | SIGSYS |
| `SIGCHLD` | 17 | SIGSTOP. It cannot be caught. |
| `SIGSTOP` | 19 | SIGCONT |
| `SIGIO` | 29 | SIGINFO |
| `SIGSYS` | 31 | SIGUSR2. A SIGSYS handler never runs. |

1-6, 8, 9, 11, 13-15, 26 and 27 are the same in both — HUP, INT, QUIT, ILL, TRAP, ABRT, FPE, KILL,
SEGV, PIPE, ALRM, TERM, VTALRM, PROF — which is why nothing obvious broke.

Two probes settled nothing; kept so they are not repeated. SIGIO: `F_SETOWN` on a pipe returns EINVAL,
so no signal was sent. SIGBUS: a writable `MAP_SHARED` mapping of a file on `/data` is refused with
`0x8002000d` (EACCES), so the probe never reached the access past EOF.

## sigprocmask's `how` is FreeBSD's, and musl's libc.a compiled in Linux's

`probe_sigmask_how()`: the mask started as {SIGALRM}, the argument was {SIGTERM}, the result was read
back raw. *Closed by ORB-34 and ORB-58; the values are asserted.*

| header value then | libc.a `sigprocmask` | libkernel `pthread_sigmask` | meaning to the kernel |
|---|---|---|---|
| `SIG_BLOCK` 0 | EINVAL | EINVAL (rc 22) | invalid |
| `SIG_UNBLOCK` 1 | blocked TERM | blocked TERM | FreeBSD SIG_BLOCK |
| `SIG_SETMASK` 2 | mask unchanged (ALRM only) | same | FreeBSD SIG_UNBLOCK |

Both entry points pass `how` through untranslated, so `SIG_BLOCK` got EINVAL and blocked nothing,
`SIG_SETMASK` unblocked a saved mask instead of restoring it, and `SIG_UNBLOCK` blocked. The same values
were compiled into libc.a members — `__block_all_sigs` used 0; `__restore_sigs`, `sigsetjmp`, `system`,
`aio` and `posix_spawn` used 2. The static audit behind that list is in ORB-34.

Two consequences, both measured:

- musl's `signal()` installed `sa_flags` 0x10000000, **Linux's** SA_RESTART, compiled into the member,
  so the overlay's header fix to 0x2 never reached it and handlers installed with `signal()` did not
  restart interrupted calls. OpenGothic's crash log installs its handlers this way.
- musl's `abort()` worked **by accident.** With a SIGABRT handler that returns, the program died inside
  abort's second `raise(6)` (backtrace `abort+0x46`) instead of reaching the final `sigprocmask(1)` and
  `hlt`: `__block_all_sigs` passed 0, got EINVAL and blocked nothing, so the second raise killed the
  process. Had the block worked, the final "unblock" (1 = FreeBSD BLOCK) would have left SIGABRT blocked
  and abort would have reached `hlt`.

⚠ The kernel reports a SIGABRT death as `exception: 0xa002031a (SYSTEM_ILLEGAL_EXCEPTION_CODE)`, not as
`signal: 6`.

## Direct memory works in 16 KiB, not 2 MiB (ORB-33)

`direct_memory_probe_last()`. Every allocation was at most 64 KiB and was released before the next; each
line was printed before its call and nothing hung.

| call | 4 KiB | 16 KiB | 64 KiB | 2 MiB |
|---|---|---|---|---|
| `sceKernelAllocateDirectMemory` length | EINVAL (`0x80020016`) | ok | ok | — |
| `sceKernelAllocateDirectMemory` alignment | EINVAL | ok | ok | ok |
| `sceKernelMapDirectMemory` length | EINVAL | ok | ok | — |
| `sceKernelMapDirectMemory` physical offset into the allocation | EINVAL (+4 KiB) | ok (+16 KiB) | — | — |

Each allocation came back aligned as asked: 16 and 64 KiB alignment at physical 0x10000, 2 MiB alignment
at 0x8200000. Every mapping returned a virtual address aligned to its alignment argument, and the first
and last bytes of each mapping were writable. `sceKernelGetDirectMemorySize()` is 0x120000000 (4.5 GiB).

So the granule is the page, 16 KiB. The 2 MiB the predecessor overlay and Mesa use is the convention
from Sony's sample allocator — reasonable for large arenas, not a kernel requirement. It becomes
`[SONY]` `ORBIS_ABI_DIRECT_ALIGN`, beside the new `[KERNEL]` `ORBIS_ABI_DIRECT_GRANULE`.

## Not measured

- **`_umtx_op` as raw syscall 454.** It cannot be issued from outside libkernel's text, and nothing
  needs it: libkernel exports a working `_umtx_op`.
- **The Vulkan CTS A/B** (64-bucket pthread against libkernel's `_umtx_op`: 49/49 against 15 aborted) is
  still the predecessor's measurement. Repeating it needs the CTS built on orbsdk — ORB-35.

## Processor sets, measured on 2026-12-31 on both consoles

| what | result |
|---|---|
| `pthread_getaffinity_np` with 8 or 16 bytes | 0; the PlayStation 4 gives `0x3f` for the main thread, the PlayStation 5 `0x1fff` |
| the same with 32 bytes, FreeBSD 11's `sizeof(cpuset_t)` | `ERANGE` (34), nothing written |
| `pthread_attr_getaffinity_np` on a new attr | 0; the first 8 bytes are all ones, the rest zero |
| `pthread_attr_setaffinity_np` with all ones, then `scePthreadCreate` | the attr accepts it; the thread is refused with `0x80020001` (`EPERM`) |
| a set with processor 2 only, given as 8, 16 or 32 bytes | the thread runs with that set |

So a set has 128 bits (`sysroot/patches/freebsd/0007`), and a copy of an attr must leave out a set that nobody chose
(`runtime/libc-fixes/src/orbis_thread.cpp`).

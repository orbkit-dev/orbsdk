---
id: doc-8
title: 'Kernel numbers re-measured on hardware, 2026-09-21'
type: specification
created_date: '2026-09-21 10:30'
updated_date: '2026-09-21 11:24'
---
Until 2026-09-21 most `[KERNEL]` numbers in `abi/orbis_abi.h` were only as good as the predecessor
overlay's measurements. They were measured again with `tests/g1-smoke` (`measure_predecessor_numbers()` and
`page_granularity_last()`). The console was running the orbsdk narrow ABI with the `x86_64-unknown-freebsd11`
triple. The raw logs are `abi/measure/g1-smoke-measure-2026-09-21.klog` (v2) and
`abi/measure/g1-smoke-page-2026-09-21.klog` (v3).

## What the predecessor had right

| number | measured | how |
|---|---|---|
| main thread stack 2 MiB | 2097152 | `pthread_attr_init`, then `pthread_attr_get_np(pthread_self())` |
| clock ids | wall 300 ms (150 ms spin, then 150 ms sleep): id0 300, id1 150, id2 150, id4 300 | `sceKernelClockGettime`, timed against `sceKernelGetProcessTimeCounter` |
| `stack_t` order sp, size, flags | readback `[8]=0x10000 [16]=0` | the libkernel `sigaltstack`, called raw with a FreeBSD-ordered buffer |
| `SS_DISABLE` 4 | read back as 0x4 | same |
| `SA_SIGINFO` 0x40 | handler received a siginfo | `sigaction` + `SIGUSR1` |
| `MAP_PRIVATE\|MAP_ANON` 0x1002 | rc 0, writable. Linux's 0x22 gives 0x80020009 (EBADF) | `sceKernelMmap` |
| `st_blocks` @0x50, 512-byte units | 4096-byte file = 8 blocks, 8192-byte dir = 16 blocks | raw stat buffer |

About the clock ids: id 4 follows wall time, so it is CLOCK_MONOTONIC. id 1 stops while the thread
sleeps, so it is CPU time, not a monotonic clock. That is the defect behind the 14.96% steady_clock
measurement. The probe does not tell id 1 (VIRTUAL, user time) apart from id 2 (PROF, user + system
time), because the spin loop makes no system calls. Only id 4 was newly asserted.

## Two things the predecessor had wrong

**`PTHREAD_STACK_MIN` is not 2048.** The header says 2048, but `pthread_attr_setstacksize` returns
EINVAL for 1024, 2048, 4096, 4097, 8192, 12288 and 16383. The first size it accepts is 16384.
The idiom `pthread_attr_setstacksize(&a, PTHREAD_STACK_MIN)` therefore fails on this console. The
predecessor's 2048 was the value of the macro and was never passed to the kernel. The real minimum
equals the page size, which is probably not a coincidence.

**The page is 16 KiB, and the kernel enforces it.** `getpagesize()` and `sysconf(_SC_PAGESIZE)` both
return 16384. Taken alone, that proves nothing, because those two functions could just be musl
reporting its own number. The decisive test protected `[+4K, +8K)` of a fresh mapping read-only
(`sceKernelMprotect` returned 0) and then wrote at `+8K`. With 4 KiB pages that write lands on a
different page and succeeds. On the console it faulted. So the kernel rounded the range out to the
whole 16 KiB page. The same test also shows that `mprotect` returning 0 on a 4 KiB range is **not**
evidence of 4 KiB pages. The kernel silently rounds out instead of refusing.

What follows from this:

- The 16 KiB that musl rounds to is correct. It moves from `[LIBC]` to `[KERNEL]` as
  `ORBIS_ABI_PAGE_SIZE`.
- A replacement libc must use 16 KiB and must answer `getpagesize()` from the kernel.
- `mprotect` on a sub-page range protects the whole 16 KiB page around it, including neighbours.
  So a 4 KiB guard page protects 16 KiB.
- The Mesa fork does not hardcode 4096. `ac_orbis_drm.c:orbis_page_size()` asks `getpagesize()`
  and gets 16384. An old note in `orbis_abi.h` said otherwise, and it was stale.

## Structs libkernel writes (ORB-9)

Measured with `tests/g1-smoke/measure_structs.cpp`. Each probe fills a buffer with 0xAA, calls
libkernel's own symbol through an `orbsdk_raw_` name, and reads back what was written. No header in
the include path takes part. Logs: `g1-smoke-structs-2026-09-21.klog`,
`g1-smoke-signum-2026-09-21.klog`.

| struct | kernel | header | verdict |
|---|---|---|---|
| `sigaction` | 32 B, `sa_flags` @8, `sa_mask` @12 | same | agree |
| `sigset_t` | 16 B written | 16 | agree |
| `rusage` | 144 B written, `ru_stime` @16, `ru_maxrss` @32 | 272 B, same offsets | harmless disagreement: musl adds a reserved tail |
| `timeval`, `timespec` | 16 B each | 16 | agree |
| `pollfd` | 8-byte stride, `revents` @6 | same | agree |
| `iovec` | base @0, len @8 | same | agree |
| `kevent` | 32-byte stride (2nd event at @32, nothing written past 64) | no header in the SDK | FreeBSD 11 layout, without the `ext[4]` that 12 added |
| `sockaddr` | byte 0 `sa_len` = 16, byte 1 family | family @1, 1 byte | agree. A Linux-shaped bind fails with EAFNOSUPPORT |

Also confirmed with the same probes:

- `SA_ONSTACK` 0x1: a handler installed with it ran with its stack pointer inside the `sigaltstack`
  range.
- libkernel's `_umtx_op`: a WAIT on a word that does not hold the expected value returns 0 at once.
  A WAIT on a matching word with a 150 ms relative timeout returns -1 with errno 60 after 150 ms.
  A WAKE lets a waiter with a 2 s deadline return 0 after 50 ms, the moment of the wake. The
  predecessor's measurement was right. The raw syscall 454 was not probed. It cannot be reached
  without issuing the syscall instruction from outside libkernel, and nothing needs it.

## The signal numbers are Linux's in the header and FreeBSD's in the kernel

This is the largest defect found. The SDK's `<bits/signal.h>` numbers signals like Linux
(`SIGBUS` 7, `SIGUSR1` 10, `SIGUSR2` 12, `SIGCHLD` 17, `SIGSTOP` 19, `SIGIO` 29, `SIGSYS` 31). The
kernel numbers them like FreeBSD. Two independent pieces of evidence, both decided by the kernel
and not by our own numbers:

- `sigaction` refuses signals 9 and 17 with EINVAL and accepts 19. FreeBSD's uncatchable pair is
  SIGKILL 9 and SIGSTOP 17. Linux's is 9 and 19.
- The kernel's own crash report for the normal exit reads `signal: 12 (SIGSYS)`. 12 is SIGSYS in
  FreeBSD and SIGUSR2 in Linux.

An earlier probe that installed a handler for the header's SIGUSR2 and then sent the header's SIGUSR2
worked. That result agrees with itself under any numbering, so it proved nothing about the kernel.

Consequences for code built on the SDK headers:

| the header's name | its number | what the kernel does with that number |
|---|---|---|
| `SIGBUS` | 7 | SIGEMT. A SIGBUS handler never runs. |
| `SIGUSR1` | 10 | SIGBUS. `kill(pid, SIGUSR1)` kills the process. |
| `SIGUSR2` | 12 | SIGSYS |
| `SIGCHLD` | 17 | SIGSTOP. It cannot be caught. |
| `SIGSTOP` | 19 | SIGCONT |
| `SIGIO` | 29 | SIGINFO |
| `SIGSYS` | 31 | SIGUSR2. A SIGSYS handler never runs. |

Numbers 1-6, 8, 9, 11, 13-15, 26 and 27 are the same in both systems. HUP, INT, QUIT, ILL, TRAP, ABRT,
FPE, KILL, SEGV, PIPE, ALRM, TERM, VTALRM and PROF all work. That is why nothing obvious broke. The
fix is ORB-34.

Two probes did not settle anything. They are kept for completeness:

- SIGIO: `F_SETOWN` on a pipe returns EINVAL, so no signal was sent.
- SIGBUS: a writable `MAP_SHARED` mapping of a file on `/data` is refused with `0x8002000d`
  (EACCES), so the probe never reached the access past EOF.

## sigprocmask's `how` is FreeBSD's, and libc.a compiles in Linux's

Measured with `probe_sigmask_how()`. Log: `g1-smoke-how-2026-09-21.klog`. The mask started as
{SIGALRM}, the argument was {SIGTERM}, and the result was read back raw.

| header value | libc.a `sigprocmask` | libkernel `pthread_sigmask` | meaning to the kernel |
|---|---|---|---|
| `SIG_BLOCK` 0 | EINVAL | EINVAL (rc 22) | invalid |
| `SIG_UNBLOCK` 1 | blocked TERM | blocked TERM | FreeBSD SIG_BLOCK |
| `SIG_SETMASK` 2 | mask unchanged (ALRM only) | same | FreeBSD SIG_UNBLOCK |

Both entry points pass `how` through untranslated. Code that blocks signals with the header's
`SIG_BLOCK` gets EINVAL and blocks nothing. Code that restores a saved mask with `SIG_SETMASK`
unblocks that mask instead. Code that unblocks with `SIG_UNBLOCK` blocks. The same values are
compiled into libc.a members: `__block_all_sigs` uses 0, and `__restore_sigs`, `sigsetjmp`,
`system`, `aio` and `posix_spawn` use 2. The static audit behind this list is in ORB-34.

libc.a's `signal()` installs `sa_flags` 0x10000000, Linux's SA_RESTART, compiled into the member.
The overlay's header fix to 0x2 does not reach it. So handlers installed with `signal()` do not
restart interrupted calls. OpenGothic's crash log installs its handlers this way.

libc.a's `abort()` works, by accident. With a SIGABRT handler that returns, the program died inside
abort's second `raise(6)` (backtrace `abort+0x46`). It did not reach the final `sigprocmask(1)`
followed by `hlt`. The reason is that `__block_all_sigs` passes `how` 0, gets EINVAL and blocks
nothing, so the second raise kills the process. If the block had worked, the final "unblock"
(1 = FreeBSD BLOCK) would have left SIGABRT blocked and abort would have reached `hlt`.

The kernel's crash report shows a SIGABRT death as `exception: 0xa002031a
(SYSTEM_ILLEGAL_EXCEPTION_CODE)`, not as `signal: 6`.

## Direct memory works in 16 KiB, not 2 MiB (ORB-33)

Measured with `direct_memory_probe_last()`. Log: `g1-smoke-dmem-2026-09-21.klog`. Every allocation
was at most 64 KiB and was released before the next one. Each line was printed before its call.
Nothing hung.

| call | 4 KiB | 16 KiB | 64 KiB | 2 MiB |
|---|---|---|---|---|
| `sceKernelAllocateDirectMemory` length | EINVAL (`0x80020016`) | ok | ok | — |
| `sceKernelAllocateDirectMemory` alignment | EINVAL | ok | ok | ok |
| `sceKernelMapDirectMemory` length | EINVAL | ok | ok | — |
| `sceKernelMapDirectMemory` physical offset into the allocation | EINVAL (+4 KiB) | ok (+16 KiB) | — | — |

Each allocation came back aligned as asked: 16 and 64 KiB at physical 0x10000, 2 MiB at 0x8200000.
Every mapping returned a virtual address aligned to its alignment argument. The first and last bytes
of each mapping were writable. `sceKernelGetDirectMemorySize()` is 0x120000000 (4.5 GiB).

So the granule is the page, 16 KiB. The 2 MiB that the predecessor overlay and Mesa use is the
convention from Sony's sample allocator. It is a reasonable choice for large arenas, but the kernel
does not require it. It becomes `[SONY]` `ORBIS_ABI_DIRECT_ALIGN`, beside the new `[KERNEL]`
`ORBIS_ABI_DIRECT_GRANULE`.

## Not measured

`_umtx_op` 454 as a raw syscall. It cannot be issued from outside libkernel's text, and nothing needs
it, because libkernel exports a working `_umtx_op`. The Vulkan CTS A/B (64-bucket pthread against
libkernel's `_umtx_op`) is still the predecessor's measurement, because repeating it needs the CTS
built on orbsdk.

---
id: doc-8
title: 'Kernel numbers re-measured on hardware, 2026-09-21'
type: specification
created_date: '2026-09-21 10:30'
updated_date: '2026-09-21 10:31'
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

## Not measured

The granularity of `sceKernelMapDirectMemory` was left out on purpose. A wrong direct-memory mapping
has hung this console before. The 2 MiB `DIRECT_ALIGN` remains Sony's sample value.

`_umtx_op` 454 and the CTS A/B result are still the predecessor's measurements.

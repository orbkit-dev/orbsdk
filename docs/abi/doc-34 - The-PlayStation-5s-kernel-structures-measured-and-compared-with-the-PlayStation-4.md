---
id: doc-34
title: "The PlayStation 5's kernel structures, measured and compared with the PlayStation 4"
type: other
created_date: '2026-12-29'
updated_date: '2026-12-29'
tags:
  - abi
  - prospero
  - measurement
---
**Status: measured on firmware 13.60, 2026-12-29, one run on one console.** It answered question P2 of the plan.

**The PlayStation 5 uses the PlayStation 4's structures and numbers**, so one set of FreeBSD 11.4 headers serves both
(decision-3). `abi/prospero_abi.h` has the numbers. `scripts/build-sysroot.sh` compiles it, and
`tests/prospero-abi/check.sh` changes each number once and requires the compile to fail.

## 1. The method

`tests/prospero-abi` fills a buffer with `0xAA`, lets the kernel write into it and logs the bytes. For the structures
that doc-8 has, it compiles the PlayStation 4's own probes, `tests/g1-smoke/measure_structs.cpp`, without a change.
A fault ends one step and not the program. The log is `abi/measure/prospero-abi-2026-12-29.klog`.

## 2. The same as on the PlayStation 4

- `stat`, `dirent`, `kevent`, `sigaction`, `sigset_t`, `stack_t`, `rusage`, `timeval`, `timespec`, `pollfd`, `iovec`,
  `sockaddr`: sizes and offsets.
- The signal numbers and flags, `sigprocmask`'s three values, the clock ids, and the 18 errno values that were
  provoked.
- Pages of 16 KiB, also as the unit of direct memory: 4 KiB is refused with `0x80020016`.
- Thread stacks: 64 KiB by default, 2 MiB for the main thread, 16 KiB at least.
- `pthread` objects are pointers. Each init writes 8 bytes, a key 4, `sem_t` 16.
- `_umtx_op` from libkernel waits, times out and wakes.
- What it refuses: a shared, writable mapping of 64 KiB over a file of 4 KiB (`0x8002000d`), and `F_SETOWN` on a pipe
  (`EINVAL`).

## 3. Different, or not known for the PlayStation 4

| | PlayStation 5 | PlayStation 4 |
|---|---|---|
| `st_dev` and `st_ino` on `/data` | real numbers, and `st_ino` is the entry's `d_fileno` | 0 (doc-5) |
| `st_nlink` on `/data` | 0 | 0 |
| processors that `sysconf` reports | 16 | 8 |
| `bind` to a port in use | `EACCES`, 13, not `EADDRINUSE` | not measured |

`std::filesystem::equivalent` can therefore tell two files apart on the PlayStation 5.

## 4. The signal frame

**Both consoles hand a signal handler the same `ucontext_t`, and it is not FreeBSD 11's.** `tests/ucontext` measured it on
the PlayStation 4 (firmware 11.00) and on the PlayStation 5: `abi/measure/ucontext-2026-12-29.klog`. The sysroot's header
has it since orb-misc.8 (`sysroot/patches/freebsd/0006`), and both ABI files assert it.

| | the consoles | FreeBSD 11 |
|---|---|---|
| `uc_mcontext` | `0x40` | `0x10` |
| `mc_rip` | `0xe0` | `0xb0` |
| `mc_fpstate` | `0x140`, `0x340` bytes, an XSAVE area with the upper halves of the YMM registers | `0xf0`, `0x200` bytes |
| `sizeof(mcontext_t)`, which is also `mc_len` | `0x480` | `0x320` |
| `sizeof(ucontext_t)` | `0x500`, and the `siginfo_t` follows | `0x370` |

With FreeBSD's header three things went wrong without an error message. A handler read and wrote other registers.
`getcontext` wrote `0x4c0` bytes into `0x370`. `makecontext` refused every context, because `mc_len` was not the size it
expected. All three work now, on both consoles: a handler changes `mc_rip`, `mc_rax` and `xmm5` and the program goes on,
and two fibres take turns with `swapcontext`.

The four words before the FPU state, `mc_orbis_unknown`: the third repeats `mc_err` or the trap with a bit set, the
fourth is the address of a page fault. On the PlayStation 4 the first two look like the last branch, from and to; on the
PlayStation 5 they are all ones.

**`mc_fsbase` is the thread pointer on the PlayStation 4, and not on the PlayStation 5.** What it is there is not known. The
program ran on with the right thread pointer after each handler.

**`si_addr` depends on the fault**, on both consoles:

| fault | signal | `si_addr` | `mc_addr` |
|---|---|---|---|
| read of an unmapped address | 11, `SIGSEGV` | the address | the address |
| read of a non-canonical address | 10, `SIGBUS` | the instruction | 0 |

## 5. Limits

- `st_uid` and `st_nlink` were 0 in every file, and the first three times of a file were equal. Their offsets follow from
  the fields around them and FreeBSD's order, not from a value of their own.
- `kevent` was measured with timers only, and sockets on the loopback address only.
- The static TLS block was at `tp-0xa0` for a segment of `0xa0` bytes. That fits the PlayStation 4's rule of rounding to 32
  bytes, and does not test it. The console test did, on 2026-12-31 (doc-41).
- The program ended with `SIGTRAP` in place of doc-29's `SIGSYS`, because its own handler took the `SIGSYS` first.

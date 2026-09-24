---
id: doc-24
title: 'SIGEV_THREAD on this kernel: measured, then built, then measured again'
type: guide
created_date: '2026-09-24'
---

Moved out of `sysroot/headers/orbis_timer.h` by ORB-77. That header was 72 lines, of which 68 were this
comment and 4 were an empty include guard: it declared nothing, and its only consumer included it to reach
the prose. ⚠ Parts of it had also gone false when musl left (ORB-18), and those are corrected here rather
than carried over — the corrections are marked, because a reader of the old header would have believed them.

## Does SIGEV_THREAD deliver on this kernel?

A header can make portable timer code **compile** while saying nothing about whether the notification
arrives, and code that compiles into a timer which never fires is worse than code that does not build: the
failure moves from the build log to a hang nobody attributes.

dEQP's `deTimer.c` is the caller that matters. Upstream's POSIX arm uses `SIGEV_THREAD`, our CTS fork cut
that arm out, and the patch could not be retired on the strength of a header alone.

### Answered 2026-08-19, at the cost of two black screens

| probe | result |
|---|---|
| `SIGEV_NONE` countdown | **works** — 100 ms armed, read at 250 ms, nothing left |
| `CLOCK_MONOTONIC` | **refused** by `timer_create`; `CLOCK_REALTIME` is what answered |
| `SIGEV_THREAD` | `timer_create` **never returns** — not an error, not a silent timer |
| the same with our interposer off | hangs identically, so it is the platform and not our `pthread_create` |

⚠ **The second run is the one that made the first mean anything.** The C library's `timer_create` calls
`pthread_create` and waits on a barrier, and `pthread_create` is ours. A confound introduced by this
repository had to be ruled out before the platform could be blamed. It was ruled out.

And the probe is **two questions, not one**, because "nothing happened" has three causes that need
separating: the timer never ran, the timer ran but `SIGEV_THREAD` is not implemented, or the clock this
platform accepts is not the one asked for.

## Then made to work

⚠ **This overlay interposes all five timer calls, which is a bigger commitment than it looks.**
`runtime/libc-fixes/src/orbis_sigev.cpp` defines `timer_create`, `timer_settime`, `timer_gettime`,
`timer_getoverrun` and `timer_delete`.

`SIGEV_THREAD` is a userspace construction everywhere — Linux does not call user functions from the kernel
either, glibc runs a helper thread — and both ingredients exist here: a `SIGEV_NONE` timer that counts down,
and threads.

⚠ **CORRECTED: the reason all five are interposed is no longer the one the header gave.** It said the
handle encoding was musl's and had been read out of musl's disassembly:

    testq %rdi,%rdi ; jns <plain-id> ; movl 0xa0(%rdi,%rdi),%edi ; andl $0x7fffffff,%edi

so a `SIGEV_THREAD` `timer_t` was a pointer with the sign bit set, with the kernel id at offset `0xa0`
inside musl's own thread structure — a layout an SDK update could move silently. **musl is gone** (ORB-18),
so that encoding is no longer anybody's, and `orbis_sigev.cpp:26-32` already carries the correction while
the deleted header did not.

What still holds, and is the live reason: the handles are **ours**, pointers into a static table, and a
range check distinguishes them from a plain kernel id without guessing. Ordinary timers go to
`ktimer_create` and come back as the plain kernel id.

⚠ **So this file is on the path of every timer in every consumer**: Mesa, the title, the CTS. The
pass-through is four lines. If timers ever stop working port-wide, look there first.

⚠ **Not promised**: the notification runs on an ordinary thread of ours, one per timer — which is what
`SIGEV_THREAD` means, not a signal context. Overrun counting comes from the kernel timer underneath.
`ORBIS_SIGEV_THREAD=0` makes `timer_create` refuse `SIGEV_THREAD` with `ENOTSUP` instead, which is still
better than the platform's answer: a caller can handle a refusal and cannot handle a hang.

## And it works, measured

| probe | result |
|---|---|
| countdown, `SIGEV_NONE` | rc 0, expired — the pass-through |
| `SIGEV_THREAD` one-shot | fired 1 after 100 ms, kernel timer 3 underneath |
| `SIGEV_THREAD` interval | fired 5 in 300 ms at 50 ms, overrun 0 |
| carried after the probe | 0 timers, 6 notifications, both torn down cleanly |

⚠ **THE INTERVAL TEST IS THE ONE THAT MATTERED, and the first verdict was wrong.** `deTimer.c` is a
periodic watchdog, and the first verdict this probe printed said the patch could go on the strength of a
**single shot**. Repeating is a different code path. It has its own measurement now, the patch is gone from
our CTS fork, and `libdeutil.a` carries `U timer_create` again — upstream's own POSIX arm, resolving here.

## ⚠ Two claims from the old header that are simply false now, and should not be revived

- *"include/signal.h adds `sigev_notify_function` and `sigev_notify_attributes`, because the SDK omits the
  two macros"* — that header went with the musl-era corrections. FreeBSD's `<signal.h>` in the sysroot has
  the fields and the macros.
- *"DEFINING `timer_create` MAKES musl's UNREACHABLE"* — there is no musl. The reason ordinary timers are
  created here is that defining the name at all makes the C library's version unreachable, which is true of
  FreeBSD's too, so the sentence survives with the wrong library named.

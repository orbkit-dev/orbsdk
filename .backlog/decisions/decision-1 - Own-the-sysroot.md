---
id: decision-1
title: Own the sysroot
date: '2026-09-20 21:12'
status: accepted
---

## Context

The ABI of a PS4 program is currently defined by four parties that never agreed with each other:
Sony's kernel and libkernel (FreeBSD 9 struct layouts, libthr pthreads, and a TCB libkernel owns);
OpenOrbis's musl 1.2.0 fork (musl/Linux headers, 32-bit `mode_t`, Linux clock ids, Linux `stack_t`
ordering, Linux ioctl numbers, 16-bit `wchar_t`); OpenOrbis's prebuilt libc++ 11 from December 2021,
compiled against those musl headers and therefore carrying the wrong `st_size` offset and the Linux
`ETIMEDOUT` value; and our own compile line.

`orbis-compat` is a fifth party whose job is to reconcile the other four at the link line, by
interposition, without being permitted to change any of them. Every load-bearing rule in the tree
follows from that prohibition: the `-isystem` ordering, `--whole-archive`, `-lc` last, the five loose
`libc16_*.o`, the force-included `orbis_prefix.h`, `sysconf` as a macro rather than a symbol, four
`stat` interposers because the prebuilt libc++ reads the field at the wide offset, a rebuilt
`std::condition_variable`, and a 40-byte `pthread_mutex_t` pin.

None of this is bad engineering. Given the constraint, each mechanism is the only correct one, and
each is documented with its failure mode and a negative control. The constraint is the fault.

The stated exit — OpenOrbis fixes its SDK and the overlay is deleted — cannot happen for any
structural item, because every one of them requires rebuilding libc and libc++ together, and that
has not happened since December 2021.

## Decision

Own the target. Build and ship our own sysroot: headers, C runtime, C++ runtime, import stubs and
platform runtime, laid out so that `--sysroot` alone is sufficient.

Stop correcting somebody else's toolchain by interposition.

## Consequences

- This is the parent decision. [[decision-2]], [[decision-3]], [[decision-4]], [[decision-5]],
  [[decision-8]], [[decision-9]] and [[decision-10]] are all consequences of it. It is executed: both
  gates closed by 2026-09-22 and the sysroot is orbsdk's own headers, libc, libm, libstdthreads, C++
  runtime, crt and import stubs ([[decision-22]]).
- The overlay disappears as a concept. What survives is the measurement corpus and the platform
  runtime, which becomes a library linked by name.
- The work is larger than continuing to patch. The project accepts that; the time budget is decades,
  not quarters.
- Reversing this means returning to interposition, which is only worth doing if owning the sysroot
  proves technically impossible rather than merely long. No such obstacle is known.

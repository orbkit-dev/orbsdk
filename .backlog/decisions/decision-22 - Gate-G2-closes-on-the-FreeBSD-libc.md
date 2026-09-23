---
id: decision-22
title: 'Gate G2 closes on the FreeBSD libc'
date: '2026-09-22 23:40'
status: accepted
---
## Context

decision-4 chose FreeBSD 11-stable's `lib/libc` top half over libkernel's exports (option C.1) and
kept a way out: if the build-system extraction stalled **three months on tedium rather than on a
technical obstacle**, switch to option C.2, a shim over Sony's `libSceLibcInternal`, which
`ps5-payload-dev/sdk` demonstrates. That was gate G2 (ORB-20), and it was deliberately left to be
decided after bring-up reached hello-world, because until then the cost of C.1 was an estimate.

The estimate was 2–4 months to a booting hello. What it actually took, all on 2026-09-22:

| step | what was reached |
|---|---|
| ORB-18 | 763 installed headers and 704 libc sources from FreeBSD's own Makefiles; two clean builds byte-identical |
| ORB-56 | 1203 syscall and libthr-seam names routed onto libkernel's exports; the whole archive links with nothing undefined |
| ORB-57 | `tests/libc/hello` on the console: 15 checks, jemalloc across 8 threads, the page size from both sides |
| ORB-58 | the C++ runtime, liborbis, the portlibs and the products; OpenGothic loads a world and is playable |
| ORB-59 | jemalloc's pages out of direct memory, which is what a world load needs |

One day to hello, two to a playable game. The gate's three-month clock started the same morning and
never got near its bound, so the schedule half of G2 does not fire.

What C.1 turned out to be worth, beyond not stalling — each of these was a predecessor-SDK defect the
new libc **removed** rather than worked around:

- the kernel's own `struct stat`, signals, `rusage`, `kevent`, `sockaddr` and `sigaction` layouts, with
  no translation layer anywhere, so the stat interposer is deleted (decision-16, doc-6);
- a 32-bit `wchar_t` that C and C++ agree on, so the wide-character replacements and the renamed
  `libc16` members are deleted (decision-15);
- jemalloc instead of musl's oldmalloc, the console's page size and overcommit compiled in, its pages
  out of direct memory (decision-19, ORB-59);
- `libm`, `libstdthreads` and the message catalogues, which musl either lacked or hid (decision-20);
- `realpath`, `glob`, `opendir` and `getcwd` answering correctly — `getcwd` returns `/` where it
  answered EPERM, which was ORB-49's defect and is the C library's own doing.

What it cost, stated so that a future reader can weigh it: four defects that only a console run found
(`opendir` on a `statfs` libkernel does not export; libkernel's `lstat` answering EPERM; the libc's
internal `_open` bypassing the path anchoring, so `fopen` could not open what `stat` had just found;
and FreeBSD's `<sys/cdefs.h>` making `_Alignof` a function-like macro, which breaks libc++'s
`<type_traits>` in C++03), plus three follow-ups that were left open rather than hidden: ORB-60 (the
libretro cores the FreeBSD headers broke), ORB-61 (what the default locale encodes — FreeBSD's C
locale is single-byte where musl's was UTF-8), ORB-62 (a module's thread-locals must not be
local-exec). Two of the three are closed: ORB-60 landed nine core patches and ORB-62 became
[[decision-24]]. **ORB-61 is still open**, and it is the one that changes what programs see.

## Decision

**G2 closes on C.1. The C library is FreeBSD 11-stable's `lib/libc` over libkernel, and this is now
the irreversible choice decision-4 said it would become.**

C.2 is not taken and is not kept warm. For the record of what was declined, the Dinkumware gaps a
`libSceLibcInternal` shim would have had to fill — enumerated because the next person deserves the
list rather than the conclusion: `getline`, `open_memstream`, `qsort_r`'s argument order, no
`fopencookie`, and libc++'s locale base, which needs either the `__bsd_locale` or the
`__libcpp_locale` shape and gets neither from Dinkumware. Against that, C.2 keeps the platform's own
`FILE` and locale ABI, which is the one thing it would have been good at.

decision-15's conditional clause is discharged with this: the target stays `x86_64-unknown-freebsd11`
with a 32-bit `wchar_t`, unconditionally. ORB-27 (revisit llvm-libc) stays open as a question for a
later year, not as a fallback: its threads are Linux-futex-only and it has no OS layer for this
kernel.

## Consequences

- **The C ABI is now published.** `FILE`, `locale_t`, `jmp_buf`, `pthread_*` and `struct stat` are
  FreeBSD 11's, and every portlib and static library built from here carries them. ORB-14 (the vcpkg
  triplet) and ORB-23 (the nightly binary cache) are unblocked, and they are the point past which
  changing the libc means rebuilding the whole catalogue rather than one sysroot.
- The sysroot's ABI stamp (decision-17) is what makes that safe in practice: a portlib built against
  other headers is refused rather than linked.
- What would reverse it, stated so the bar is visible: a defect in FreeBSD 11's libc that this kernel
  cannot be made to satisfy at all — not an inconvenience, and not a missing function, since a missing
  function can be added to the libc we now build ourselves. Nothing in ORB-19's remaining list is of
  that kind.
- decision-4's fallback clause is spent. A future reader finding "switch to C.2 if it stalls" there
  should read this decision instead.
- The three-month clock is retired. It was worth setting: it made the cost of C.1 a thing to measure
  rather than a thing to argue about, and the measurement came in at one day.

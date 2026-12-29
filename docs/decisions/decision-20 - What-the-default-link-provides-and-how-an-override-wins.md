---
id: decision-20
title: 'What the default link provides, and how an override wins'
date: '2026-09-22 19:14'
status: accepted
---
## Context

The SDK's musl kept nearly everything in one archive: the math functions, C11 `<threads.h>`, the
allocator, `malloc_usable_size` in `<stdlib.h>`. Every port in this tree was written against that, so
`-lm` never appeared in a link line and nobody asked where `mtx_init` came from. FreeBSD splits the
same ground across `libc`, `libm` and `libstdthreads`, and declares some of it in other headers.

At the same time orbsdk keeps a small set of corrections that the C library does not do
(`runtime/libc-fixes`, nine members since ORB-58): a diagnosis before `abort()` on a console where
fd 2 goes nowhere, `backtrace(3)`, the C++ guard variables, a usable `clock_gettime`, path anchoring
for a kernel that refuses relative paths, `SIGEV_THREAD`, and a stack floor in `pthread_create`.
Every one of those names is also defined by something later on the link line — the C library,
libc++abi or libkernel — and nothing in a program references ours: the program calls `open()`, and
`open` resolves from libkernel's import library without anyone asking for a correction.

The musl-era link pulled them in with `--whole-archive`, which worked only because musl's archive
members were never reached: the overlay's definitions were simply first and the libc's members were
never extracted. Against FreeBSD's libc, `--whole-archive` defines `abort` while `libc.a`'s
`abort.c.o` defines `abort` too, and any program that reaches both gets a duplicate symbol. It is an
override by accident of link order, not by construction.

## Decision

**The default link provides the whole C environment, and each override is forced by name.**

`-lm` and `-lstdthreads` are in `orbis-exe.cfg`, `orbis-module.cfg` and both `.pc` files although a
FreeBSD program has to ask for them. An archive member nothing references is not pulled in, so the
cost is nothing, and the alternative is every port in this tree carrying a link-line change that says
nothing about the port.

`-lstdthreads` is not only convenience. With musl's `<threads.h>` gone and nothing in its place, Mesa
compiled `src/c11/threads_posix.c` and OpenGothic's dmusic compiled its own vendored c11threads, and
the link failed on fifteen duplicate symbols — two libraries each growing a private C11 threads
implementation because the platform had none. FreeBSD's `lib/libstdthreads` is that implementation,
so orbsdk builds it and installs `<threads.h>` beside it.

**Each override is forced with `-Wl,-u,<name>`**, and the names are listed in one place
(`scripts/build-sysroot.sh`, the `OVERRIDE` array), each with the reason it exists. `-u` puts the name
in the undefined set before the archives are read, so the first archive that defines it wins, and
`liborbis-compat.a` is ahead of `-lc`. The libc's own member is then never pulled for that name.

`scripts/build-runtimes.sh` checks the other half of the invariant: for every name that
`liborbis-compat.a` and `libc.a` both define, the libc's member must define **nothing else**. A member
defining a second function could still be pulled in for that function and arrive with a second
definition of ours, which is a duplicate symbol at every link. Today both such members —
`stdlib/abort.c.o` and `gen/assert.c.o` — define exactly one name each.

## Consequences

- A port needs no link-line change for maths or C11 threads, and no port defines `mtx_init` itself.
- The overrides are a list a reader can count, with a reason each. ORB-19 deletes them one at a time
  by measuring whether this libc still needs them; each deletion is one line here and one file.
- ⚠ **Forcing by name means a wrong name is a silent no-op.** `-u` on a symbol nothing defines does not
  fail the link, so an override can be dead for months. `orbis_abort_report.c` defined `abort_message`
  while libc++abi 22 calls `__abort_message`, with two underscores, and every libc++abi diagnosis went
  to fd 2, which goes nowhere on this kernel (ORB-64). Both spellings are in the list now. A new
  override is worth checking against `llvm-nm` on the archive that is supposed to call it.
- An override of a name whose libc member defines more than that name is refused at build time, with
  the sibling names printed. The repair is to rename ours or to drop the override, not to add
  `--allow-multiple-definition`, which would pick a definition silently.
- `--whole-archive` is gone from the default link. `scripts/build-sysroot.sh` still emits
  `ORBSDK_SYSROOT_WHOLE_ARCHIVE` into `orbsdk-config.cmake` and nothing reads it any more; it stays as
  the interface.
- Three libraries are now built from FreeBSD source rather than one: `libc.a`, `libm.a`,
  `libstdthreads.a`. `libstdthreads` is 11 KiB and its `<threads.h>` ships beside it rather than in
  `include/`, so `scripts/build-sysroot.sh` copies that one header by hand.

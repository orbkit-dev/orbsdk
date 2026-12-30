---
id: doc-11
title: 'The overlay inside orbsdk: verdicts per member, merged headers'
type: specification
created_date: '2026-09-21 14:51'
updated_date: '2026-09-23 09:51'
---
ORB-39, ORB-58. What is left of the predecessor overlay inside orbsdk: nine archive members, each waiting on something the C library still does not do.

orbis-compat's sources moved in from commit ff3c795 — `src/`, `crt/` and `test/` to `runtime/libc-fixes/` with its `LICENSE` (MIT), `NOTICE.md` and `LICENSING.md`; `include/` into `sysroot/headers` — together with orbsdk's own `orbis_signal.c` and `orbis_stat_paths.cpp` from `sysroot/transitional`. The move's point was the compiler: the overlay's own build used the host clang, freebsd12 and the SDK's libc++ 11, so its C++ members were compiled against libc++ 11 while being linked with libc++ 22. `scripts/build-runtimes.sh` builds all of it with the pinned LLVM, decision-15's triple and libc++ 22's headers.

## The nine members, and what each is waiting for

ORB-19 measures them against this libc.

| member | still there because |
|---|---|
| orbis_abort_report | fd 2 goes nowhere on this console, so `abort()`, `__assert` and libc++abi's `abort_message` must say why through klog first. `__assert_fail` is kept as a second spelling for anything compiled against a glibc or musl header of its own |
| orbis_backtrace | FreeBSD 11 keeps `backtrace(3)` in libexecinfo, which orbsdk does not build |
| orbis_clock | the clock ids are FreeBSD's now, but the counter behind them is still the one measured in doc-8 |
| orbis_cxa_guard | libc++abi's guard reports a false recursive initialization on this platform's thread ids |
| orbis_mem | the memory census a failed allocation prints |
| orbis_mmap | the direct-memory pool, **and since ORB-59 it is what every heap is served out of** (see the trap below) |
| orbis_paths | the kernel refuses relative paths and `getcwd` answers EPERM (doc-6, ORB-19) |
| orbis_sigev | `timer_create` with `SIGEV_THREAD` never returns on this kernel. The `sigev_notify` number the kernel accepts is musl's, which is no longer the header's, so the mapping is spelled out in the file |
| orbis_thread | `pthread_create`'s stack floor and the reportable overflow |

⚠ **The trap in orbis_mmap, which cost a day.** Between ORB-58 and ORB-59 this row said "it is not
reached any more", and that was true: it had interposed musl's `__mmap`/`__munmap`/`__madvise`, and
jemalloc takes its pages through its own `pages_map` instead — so the direct-memory carve-out became
unreachable and a program's heap was flexible memory only, the pool that overflowed in OpenGothic.
ORB-59 closed it by giving jemalloc three weak page hooks
(`runtime/libc/patches/0004-jemalloc-page-hooks.patch`) which this file defines:
`__orbsdk_pages_map`, `__orbsdk_pages_unmap`, `__orbsdk_pages_owned`, forced into the link by
`-Wl,-u,__orbsdk_pages_map`. `sysroot/headers/orbis_mmap.h` states what the provider must guarantee,
and ORB-63 is what reporting a successful *decommit* from it cost.

## The archive and the link

The archive keeps the name `liborbis-compat.a`. `scripts/build-runtimes.sh` asserts the member count, and that script is the one place the number is stated, so a future deletion breaks the build rather than a sentence here. `liborbsdk-signal.a` and `liborbsdk-transitional.a` are gone, and so is `--whole-archive`: each member is forced into the link by name (decision-20). Measured 2026-09-23: 46 global definitions (`T`/`D`/`B`/`R`), 52 counting the weak ones.

⚠ A name this archive and `libc.a` both define is safe only because the `-u` forcing pulls our member first — but if libc's member for that name also defined something else the program calls, it would be pulled for *that* name and arrive with a second definition of ours. `build-runtimes.sh` checks for exactly this, per symbol.

The members that defined only `orbis_*` names — orbis_env, orbis_log, orbis_sysconf — are in liborbis (ORB-40, doc-10 *The link*), which is linked by name like any other library. The fourth, orbis_timer, has no implementation in either archive: what survives of it is `sysroot/headers/orbis_timer.h`, an empty include guard wrapping the SIGEV_THREAD measurements of 2026-08-19, which `orbis_sigev.cpp` includes.

## Headers

`sysroot/headers` is 17 headers, and one of them still has an `#include_next`: `orbis/_types/ime_dialog.h`. `build-sysroot.sh` merges each `#include_next` with the text of the same header from the layer below, so the assembled sysroot has none (doc-10 has the layer trap).

**A defect the move exposed:** `orbis_mmap.cpp` called `sceKernel*` without including `<orbis/libkernel.h>`. The SDK's libc++ 11 included that header from `__threading_support`, so `<atomic>` supplied the declarations by accident. libc++ 22 does not, and the include is now explicit.

## Checks

`tests/libc-fixes/check.sh` runs the overlay's own checks against the sysroot. Each one that can pass is also shown to fail when what it tests is taken away:

- `declarations.c` compiles on the sysroot — `malloc_usable_size` through `<stdlib.h>`, sigevent's `SIGEV_THREAD` fields, `sa_sigaction`, `-ENODATA`, `sigaltstack`; each broke a build once. Its negative control and `sizes.c` are gone: the type sizes moved to `abi/orbis_abi.h` when the headers became FreeBSD's, asserted against the kernel with a negative control per patch (ORB-18, ORB-58).
- All 17 headers in `sysroot/headers` are self-contained, in C or C++ as each one's contents require.
- `runtime/crt/check-elf.sh` accepts a program and a module linked on the sysroot and refuses them without their parameter sections (ORB-36 replaced the transitional crt and `crt_abi.sh`).
- `check-env-knobs.sh` passes, together with its self-test: every `ORBIS_*` knob goes through `orbis_env_get`.
- The direct-memory pool holds its invariants on the host — alignment, the trims and partial unmaps jemalloc does, reuse arriving zeroed, and a shadow model that refuses two overlapping live ranges. The pool was written against musl, which unmapped exactly what it was given; assuming jemalloc does the same cost a console run (ORB-59).
- `open` in a linked program does not call `_open` (doc-21's table makes `_open` a jump to `open`, so it would recurse until the stack ends) and does reach `sceKernelOpen`.

## Compiler identity

Every object in an orbsdk program is built by the pinned compiler, and nothing else. Measured 2026-09-23: `llvm-readelf -p .comment tests/g1-smoke/build/g1smoke.elf` gives `clang version 22.1.8` and no other. Host clang 23.1.1 went with ORB-38; 11.0.0 and 18.1.4 came from the SDK's prebuilt musl `libc.a` and the `libc16_*.o` objects cut out of it, and left with musl (ORB-18, ORB-58).

`ports/opengothic/build.sh` is the check: every `clang version` in the linked executable must be the pinned one, and its list of accounted prebuilt inputs is empty on purpose, so one creeping back in is visible. That script, `tests/sonic3air` and `tests/vkglcts` also fail if the build so much as names `orbis-porting-kit` or `orbis-compat`; nothing is read from either checkout any more (ORB-40, ORB-41).

`orbis_stat.h` stays in `sysroot/headers`, because OpenGothic's boot probe uses its offset constants. The two functions it declares (`rawKernelFstat`, `sonyStatQword`) were defined in a deleted member and nothing in orbsdk calls them.

---

# History

## The two passes that got it here

**ORB-39, the verdict pass.** Each member was sorted by the overlay README's `nm` rule: one that
defines libc or C++ runtime names is a **correction** and stays; one that defines only `orbis_*` names
is a **library** and went to liborbis in ORB-40. Twelve corrections came out of it — the nine above,
plus orbis_malloc, orbis_thread_atexit and orbis_wchar32. Three libraries moved (orbis_env, orbis_log,
orbis_sysconf); orbis_timer was called a library but no implementation survives, only its header. Two
members were deleted outright: **orbis_cv_fix**, libc++ 11's rebuilt `condition_variable`, which ORB-1
proved unnecessary on libc++ 22, and **orbis_stat**, the fstat/stat/lstat layout translation, under
decision-16 — lstat, fstatat and path anchoring lived on in `orbis_stat_paths.cpp` (doc-6).

**ORB-58, 2026-09-22, the FreeBSD libc pass.** Three of those twelve corrections had nothing left to
do, and neither did four things the verdict pass never covered. All seven are **deleted**, because the
C library does the work:

| member | why it is gone |
|---|---|
| orbis_malloc | jemalloc is the allocator, inside the libc (decision-19) |
| orbis_wchar32 (and its width table) | `wchar_t` is 32-bit in both languages and the libc's wide functions agree |
| orbis_thread_atexit | FreeBSD's libc defines `__cxa_thread_atexit_impl` (`stdlib/cxa_thread_atexit_impl.c`) |
| orbis_map_file | `__map_file` was musl's internal; nothing calls it |
| orbis_signal | it replaced the libc.a members that compiled Linux's signal values in; FreeBSD's are the kernel's |
| orbis_stat_paths | `stat` and `lstat` are the libc's, over libkernel; path anchoring stays in orbis_paths |
| the `libc16` objects and `tools/check-wchar-link.sh` | there is no 16-bit `mbtowc` to rename |

The musl half of orbis_thread went too: it had set `__libc.threads_minus_1`, and orbsdk's libc sets
`__isthreaded` at startup instead (doc-21).

Three overlay headers had collided with orbsdk's and were merged by hand into one file each —
`bits/alltypes.h`, `stdlib.h` and `signal.h`, keeping the overlay's `sa_sigaction` fix, `stack_t` shim
and `sigev_*` macros. All three are gone with musl: FreeBSD gets each of them right (doc-20 has the
list of deleted musl-era corrections).

## malloc under threads (ORB-50), on the SDK's musl 1.1.2x

Both defects were measured with deqp-vk's multithreaded object_management group on 2026-09-22, and
both left with musl and `orbis_malloc`. Kept because the *shape* recurs: an allocator that is correct
single-threaded and silently unlocked on this console, because the thing that was supposed to tell it
about threads is libkernel and not the C library.

- **No locks.** musl's malloc and internal `__lock` lock only while `__libc.threads_minus_1` (offset 12) is non-zero, and only musl's own `pthread_create` raises it. orbsdk's threads start through libkernel, so it stayed 0 and every allocation ran unlocked. `orbis_thread` set it on the first `pthread_create`, and the build checked the offset against `__lock.lo`. `__libc.threaded` (offset 4, stdio's FILE locks) was left at 0: `__lockfile` compares a tid read from `%fs:0x38`, which is not musl's thread structure on this console, so two threads printing through one FILE were unsynchronised.
- **Unbounded heap growth.** With the locks on, oldmalloc's `free` still unbins a free neighbour before it rebins the merged chunk. A concurrent `malloc` sees empty bins and expands the heap. `__expand_heap` has no brk here, and every mmap it makes is larger than the last (16 KiB << step/2). **The heap reached the 1.5 GiB carve-out cap while the program held 9 MiB.** musl fixed this in 1.2.1 (commit 3e16313f, a split/merge lock), and upstream then fixed its own fix twice: cb5babdc (a shrinking `realloc` copied the old size into the smaller block, which crashed RetroArch at start) and fca7428c (shrink in place again). `orbis_malloc.c` was 1.1.24's `malloc.c` with all three applied.

Result: deqp-vk `cases-object-mt.txt` 134/134 and the one-device list 90/90. Before the fix, both
stopped on `VK_ERROR_OUT_OF_HOST_MEMORY`.

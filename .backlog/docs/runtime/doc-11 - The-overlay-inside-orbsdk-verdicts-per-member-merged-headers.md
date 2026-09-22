---
id: doc-11
title: 'The overlay inside orbsdk: verdicts per member, merged headers'
type: specification
created_date: '2026-09-21 14:51'
updated_date: '2026-09-21 16:17'
---
ORB-39. orbis-compat's sources moved into orbsdk from commit ff3c795:

- `src/`, `crt/` and `test/` went to `runtime/libc-fixes/`, with its `LICENSE` (MIT), `NOTICE.md` and `LICENSING.md`.
- `include/` went into `sysroot/headers`.
- orbsdk's own `orbis_signal.c` and `orbis_stat_paths.cpp` moved there from `sysroot/transitional`.

`scripts/build-runtimes.sh` now builds all of it with the pinned LLVM, decision-15's triple and libc++ 22's headers. The overlay's own build used the host clang, freebsd12 and the SDK's libc++ 11, and the overlay's C++ members were compiled against libc++ 11 while being linked with libc++ 22. That mismatch is what this move fixes.

## Verdicts, one per member

The test is the overlay README's `nm` rule. A member that defines libc or C++ runtime names is a **correction**. A member that defines only `orbis_*` names is a **library**, and the library members go to liborbis in ORB-40.

| member | defines | verdict |
|---|---|---|
| orbis_abort_report | `abort`, `__assert_fail`, `abort_message` | kept, correction. It also keeps libc.a's broken `abort.lo` out of the link (ORB-34) |
| orbis_backtrace | `backtrace`, `backtrace_symbols(_fd)` | kept, correction (execinfo the SDK lacks) |
| orbis_clock | `clock_gettime` | kept, correction (clock ids, doc-8) |
| orbis_cxa_guard | `__cxa_guard_*` | kept, correction |
| orbis_malloc | `malloc`, `calloc`, `realloc`, `free`, `__bin_chunk`, `__malloc_donate`, `__malloc_replaced` | added in ORB-50, correction. Keeps libc.a's `malloc.lo` out of the link; see below |
| orbis_mem | `operator new`/`new[]` family | kept, correction |
| orbis_mmap | `__mmap`, `__munmap`, `__madvise` | kept, correction (direct-memory backing) |
| orbis_paths | path anchoring for open/fopen and friends | kept, correction |
| orbis_sigev | `timer_create` family | kept, correction (sigevent layout, SIGEV_THREAD guard) |
| orbis_thread | `pthread_create` | kept, correction (stack policy; since ORB-50 also marks musl multithreaded) |
| orbis_thread_atexit | `__cxa_thread_atexit_impl` | kept, correction |
| orbis_wchar32 | the 32-bit wide-character functions | kept, correction (the other half is libc16) |
| orbis_env | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_log | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_sysconf | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_timer | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_cv_fix | libc++ 11's condition_variable, rebuilt | **deleted**. ORB-1 proved it unnecessary on libc++ 22 |
| orbis_stat | fstat/stat/lstat layout translation | **deleted** (decision-16). lstat, fstatat and path anchoring live on in `orbis_stat_paths.cpp` (doc-6) |

`orbis_stat.h` stays in `sysroot/headers`, because OpenGothic's boot probe uses its offset constants. The two functions it declares (`rawKernelFstat`, `sonyStatQword`) were defined in the deleted member, and nothing in orbsdk calls them.

The archive keeps the name `liborbis-compat.a`. Since ORB-40 it has the corrections (12 since ORB-50's `orbis_malloc`), and the build asserts that count; the four library members are in liborbis (doc-10, The link). Its global symbols are the old archive's 143 (without the two deleted members) plus four libc++ 22 inline instantiations that replace libc++ 11 references.

## malloc under threads (ORB-50)

Two defects in the SDK's musl 1.1.2x, both measured with deqp-vk's multithreaded object_management group on 2026-09-22.

- **No locks.** musl's malloc and internal `__lock` lock only while `__libc.threads_minus_1` (offset 12) is non-zero, and only musl's own `pthread_create` raises it. orbsdk's threads start through libkernel, so it stayed 0 and every allocation ran unlocked. `orbis_thread` now sets it on the first `pthread_create`, and the build checks the offset against `__lock.lo`. `__libc.threaded` (offset 4, stdio's FILE locks) is left at 0: `__lockfile` compares a tid read from `%fs:0x38`, which is not musl's thread structure on this console. Two threads printing through one FILE are therefore still unsynchronised. Nothing addresses that yet.
- **Unbounded heap growth.** With the locks on, oldmalloc's `free` still unbins a free neighbour before it rebins the merged chunk. A concurrent `malloc` sees empty bins and expands the heap. `__expand_heap` has no brk here, and every mmap it makes is larger than the last (16 KiB << step/2). The heap reached the 1.5 GiB carve-out cap while the program held 9 MiB. musl fixed this in 1.2.1 (commit 3e16313f, a split/merge lock). `orbis_malloc.c` is 1.1.24's `malloc.c` with that commit applied. It has local stand-ins for musl's internal headers, and its locks spin with `pause` and then `sched_yield`, because the SDK's `__wait` is an empty function. The chunk layout is unchanged, so libc.a's `memalign.lo` and `malloc_usable_size.lo` still work with it. Upstream fixed its own fix twice, and both follow-ups are applied: cb5babdc (a shrinking `realloc` copied the old size into the smaller block, which crashed RetroArch at start) and fca7428c (shrink in place again). `tests/libc-fixes/check.sh` runs the allocator on the host under threads, and the version without the follow-ups fails it.

Result: deqp-vk `cases-object-mt.txt` 134/134, and the one-device list 90/90. Before the fix, both stopped on `VK_ERROR_OUT_OF_HOST_MEMORY`.

## Headers

Three overlay headers collided with orbsdk's and were merged by hand into one file each: `bits/alltypes.h` (the overlay's pthread-attr and wchar_t typedefs, then orbsdk's `mode_t`), `stdlib.h` (`arc4random` and `malloc_usable_size`) and `signal.h`. In `signal.h` the overlay's `sa_sigaction` fix, `stack_t` shim and `sigev_*` macros are kept, and its `SA_*`/`SS_DISABLE` values, identical to orbsdk's, are not repeated. The other 25 overlay headers were copied as they were. `sysroot/headers` now has 7 wrappers with one `#include_next` each, and `build-sysroot.sh` inlines them.

## A defect the move exposed

`orbis_mmap.cpp` called `sceKernel*` without including `<orbis/libkernel.h>`. The SDK's libc++ 11 included that header from `__threading_support`, so `<atomic>` supplied the declarations by accident. libc++ 22 does not, and the include is now explicit.

## Checks

`tests/libc-fixes/check.sh` runs the overlay's own checks against the sysroot. Each one has its negative control:

- `sizes.c` and `declarations.c` pass on the sysroot and fail on the SDK's headers alone.
- All 29 headers are self-contained.
- The crt's check: `runtime/crt/check-elf.sh` accepts a program and a module linked on the sysroot and refuses them without their parameter sections (ORB-36 replaced the transitional crt and `crt_abi.sh`).
- `check-env-knobs.sh` passes, together with its self-test.

## Compiler identities

After ORB-39 and ORB-38, OpenGothic, the smoke test, hello and triangle carry only 22.1.8 (pinned), 11.0.0 and 18.1.4 (the SDK's libc.a and the libc16 objects cut from it). The host clang 23.1.1 is gone, and `tests/opengothic/build.sh` now fails if it comes back.

## Still read from orbis-compat

`orbis-compat/optional/` (the `ps4-app` helper that hello and OpenGothic use), and `orbis_compat_locate()` in the kit's CMake module, which checks that the checkout exists. Both go in ORB-40 and ORB-41.

## What the FreeBSD libc took over (ORB-58, 2026-09-22)

The table above is the musl-era verdict. With FreeBSD's `lib/libc` in the sysroot, seven of those
members had nothing left to do and are **deleted**, because the C library does the work:

| member | why it is gone |
|---|---|
| orbis_malloc | jemalloc is the allocator, inside the libc (decision-19) |
| orbis_map_file | `__map_file` was musl's internal; nothing calls it |
| orbis_signal | it replaced the libc.a members that compiled Linux's signal values in; FreeBSD's are the kernel's |
| orbis_stat_paths | `stat` and `lstat` are the libc's, over libkernel; path anchoring stays in orbis_paths |
| orbis_wchar32 (and its width table) | `wchar_t` is 32-bit in both languages and the libc's wide functions agree |
| orbis_thread_atexit | FreeBSD's libc defines `__cxa_thread_atexit_impl` (`stdlib/cxa_thread_atexit_impl.c`) |
| the `libc16` objects and `tools/check-wchar-link.sh` | there is no 16-bit `mbtowc` to rename |

`liborbsdk-signal.a` and `liborbsdk-transitional.a` are gone with them, and so is `--whole-archive`:
each of the nine remaining members is forced into the link by name (decision-20).

The nine that remain, and what each is waiting for (ORB-19 measures them against this libc):

| member | still there because |
|---|---|
| orbis_abort_report | fd 2 goes nowhere on this console, so `abort()`, `__assert` and libc++abi's `abort_message` must say why through klog first. `__assert_fail` is kept as a second spelling for anything compiled against a glibc or musl header of its own |
| orbis_backtrace | FreeBSD 11 keeps `backtrace(3)` in libexecinfo, which orbsdk does not build |
| orbis_cxa_guard | libc++abi's guard reports a false recursive initialization on this platform's thread ids |
| orbis_clock | the clock ids are FreeBSD's now, but the counter behind them is still the one measured in doc-8 |
| orbis_mem | the memory census a failed allocation prints |
| orbis_mmap | ⚠ the direct-memory pool, **and it is not reached any more**. It interposed musl's `__mmap`/`__munmap`/`__madvise`, which no longer exist; jemalloc takes its pages through its own `pages_map`. The carve-out machinery is kept for that work (ORB-19), and until then a program's heap is flexible memory only — which is the pool that overflowed in OpenGothic (see `sysroot/headers/orbis_mmap.h`) |
| orbis_paths | the kernel refuses relative paths and `getcwd` answers EPERM (doc-6, ORB-19) |
| orbis_sigev | `timer_create` with `SIGEV_THREAD` never returns on this kernel. The `sigev_notify` number the kernel accepts is musl's, which is no longer the header's, so the mapping is spelled out in the file |
| orbis_thread | `pthread_create`'s stack floor and the reportable overflow; the musl `__libc.threads_minus_1` half is gone, because orbsdk's libc sets `__isthreaded` at startup |

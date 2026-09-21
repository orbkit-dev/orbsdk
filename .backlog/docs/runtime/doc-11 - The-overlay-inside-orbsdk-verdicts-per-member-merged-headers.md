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
| orbis_mem | `operator new`/`new[]` family | kept, correction |
| orbis_mmap | `__mmap`, `__munmap`, `__madvise` | kept, correction (direct-memory backing) |
| orbis_paths | path anchoring for open/fopen and friends | kept, correction |
| orbis_sigev | `timer_create` family | kept, correction (sigevent layout, SIGEV_THREAD guard) |
| orbis_thread | `pthread_create` | kept, correction (stack policy) |
| orbis_thread_atexit | `__cxa_thread_atexit_impl` | kept, correction |
| orbis_wchar32 | the 32-bit wide-character functions | kept, correction (the other half is libc16) |
| orbis_env | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_log | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_sysconf | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_timer | only `orbis_*` | library; moved to runtime/liborbis (ORB-40) |
| orbis_cv_fix | libc++ 11's condition_variable, rebuilt | **deleted**. ORB-1 proved it unnecessary on libc++ 22 |
| orbis_stat | fstat/stat/lstat layout translation | **deleted** (decision-16). lstat, fstatat and path anchoring live on in `orbis_stat_paths.cpp` (doc-6) |

`orbis_stat.h` stays in `sysroot/headers`, because OpenGothic's boot probe uses its offset constants. The two functions it declares (`rawKernelFstat`, `sonyStatQword`) were defined in the deleted member, and nothing in orbsdk calls them.

The archive keeps the name `liborbis-compat.a`. Since ORB-40 it has the 11 corrections, and the build asserts that count; the four library members are in liborbis (doc-10, The link). Its global symbols are the old archive's 143 (without the two deleted members) plus four libc++ 22 inline instantiations that replace libc++ 11 references.

## Headers

Three overlay headers collided with orbsdk's and were merged by hand into one file each: `bits/alltypes.h` (the overlay's pthread-attr and wchar_t typedefs, then orbsdk's `mode_t`), `stdlib.h` (`arc4random` and `malloc_usable_size`) and `signal.h`. In `signal.h` the overlay's `sa_sigaction` fix, `stack_t` shim and `sigev_*` macros are kept, and its `SA_*`/`SS_DISABLE` values, identical to orbsdk's, are not repeated. The other 25 overlay headers were copied as they were. `sysroot/headers` now has 7 wrappers with one `#include_next` each, and `build-sysroot.sh` inlines them.

## A defect the move exposed

`orbis_mmap.cpp` called `sceKernel*` without including `<orbis/libkernel.h>`. The SDK's libc++ 11 included that header from `__threading_support`, so `<atomic>` supplied the declarations by accident. libc++ 22 does not, and the include is now explicit.

## Checks

`tests/libc-fixes/check.sh` runs the overlay's own checks against the sysroot. Each one has its negative control:

- `sizes.c` and `declarations.c` pass on the sysroot and fail on the SDK's headers alone.
- All 29 headers are self-contained.
- `crt_abi.sh` passes for the crt built by the pinned clang and fails against a decoy.
- `check-env-knobs.sh` passes, together with its self-test.

## Compiler identities

After ORB-39 and ORB-38, OpenGothic, the smoke test, hello and triangle carry only 22.1.8 (pinned), 11.0.0 and 18.1.4 (the SDK's libc.a and the libc16 objects cut from it). The host clang 23.1.1 is gone, and `tests/opengothic/build.sh` now fails if it comes back.

## Still read from orbis-compat

`orbis-compat/optional/` (the `ps4-app` helper that hello and OpenGothic use), and `orbis_compat_locate()` in the kit's CMake module, which checks that the checkout exists. Both go in ORB-40 and ORB-41.

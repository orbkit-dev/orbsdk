# Measured evidence

Raw data behind the decisions in `docs/decisions/` and the phases in `plan.md`. Nothing here is a
build input. It is kept so that a claim can be checked without repeating the work that produced it.

| file | what it is | supports |
|---|---|---|
| `libkernel-exports.json` | The export table of `libkernel.prx`, from ps4libdoc | decision-4, decision-9 |
| `libscelibcinternal-exports.json` | The export table of `libSceLibcInternal.prx`, from ps4libdoc | decision-4 (the C.2 fallback) |
| `openorbis-v0.5.4-filelist.txt` | Every path in the OpenOrbis v0.5.4 release | decision-7, decision-8 |

| `g3-hello-2026-12-29.klog` | `tests/prospero-hello` on a PS5, firmware 13.60: a folder title with `eboot.bin` and `sce_module/libc.prx`, build id `fed34e92`. Reduced to the program's own lines and the registers of its planned fault. The character after `hel` marks the channel, and was off by one: `held?` is the debug channel, `helo?` (stdout) never came | decision-31, gate G3 |
| `prospero-runtime-2026-12-29.klog` | `tests/prospero-runtime` on a PS5, firmware 13.60, in the folder of the G3 title. Reduced to the program's own lines and its end | doc-33 |
| `prospero-abi-2026-12-29.klog` | `tests/prospero-abi` on a PS5, firmware 13.60, in the folder of the G3 title. Reduced to the program's own lines and its end | doc-34 |
| `ucontext-2026-12-29.klog` | `tests/ucontext` on a PS4 and a PS5: the signal frame. Reduced to the program's own lines. On the PS5 it still checked `mc_fsbase`, hence its two failures | doc-34 |
| `sony-structs-2026-12-30.klog` | `tests/sony-structs` (`a6d3c00`) on a PS4, firmware 11.00, with a person at the pad. Reduced to the program's own lines. ⚠ The three `turn` lines prove nothing; doc-37 | doc-37 |

## What these establish

**`libkernel-exports.json`** — libkernel exports both `sce*` and bare POSIX names: 150 `pthread_*`
beside 133 `scePthread*`, plus `__error`, `_umtx_op`, `__tls_get_addr`, `mmap`, `munmap`, `mprotect`,
`madvise`, `open`, `read`, `write`, `fstat`, `getdirentries`, `socket`, `connect`, `kevent`, `poll`,
`sigaction`, `sigaltstack`, `sigprocmask`, `clock_gettime`, `nanosleep`, `sysconf`, `getpagesize`,
`environ`, `sysarch`, `amd64_set_fsbase`, `dlopen`, `dlsym`.

Absent: `syscall`, the public `__sys_*` entry points, `setjmp`, `fork`, `getcwd`, `uname`. Combined
with the rule that the syscall instruction may only be issued from libkernel's own text, that is why
every libc for this platform bottoms out in these exports, and why the TCB belongs to libkernel.

**`libscelibcinternal-exports.json`** — 3025 exports. `setjmp` and `longjmp` live here rather than in
libkernel. The C++ runtime is Dinkumware old-ABI `std::` — 952 `_ZNSt*` symbols, names like `_Stoul`,
`_Xtime_get_ticks`, `_Mtxlock`, and zero `std::__1` symbols. That is what makes it a possible C
library and an impossible C++ library.

## Not kept here, and where to get it again

- **OpenOrbis's musl fork.** The facts taken from it: `bits/alltypes.h` line 10 is
  `typedef unsigned short wchar_t;`; `syscall_arch.h` is `#if 0`'d out; roughly 300 files carry
  `#ifdef PS4` replacing the syscall with a libkernel call; `src/thread/ps4/` is 85 zero-byte override
  files; `lib/libpthread.a` and `lib/libm.a` are 8-byte empty archives. Re-fetch from the OpenOrbis
  toolchain repository.
- **Clang's PS4 target definition.** `clang/lib/Basic/Targets/OSTargets.h` and
  `clang/lib/Basic/Targets/../../Driver/ToolChains/PS4CPU.cpp` at the pinned LLVM version:
  `WCharType = UnsignedShort`, `__FreeBSD__ 9`, `__FreeBSD_cc_version 900001`, `__ORBIS__`, `__SCE__`,
  `MaxTLSAlign 256`. ORB-8 re-reads these; do not cache them, read them at the version in `llvm.lock`.
- **Struct layout measurements.** Those are not archived as prose — they become `static_assert`s in
  `abi/orbis_abi.h` (ORB-3), with the probe that produced each one beside it in this directory.

## Provenance

The export tables come from the public ps4libdoc database, which carries no licence. They are facts
about an interface, kept as reference. See decision-7 for how the same question is handled for the
import stubs, and ORB-12 for owning the database outright.

## Evidence for each number in orbis_abi.h

Every `[KERNEL]` and `[SONY]` constant, and where the measurement behind it lives. "Reproduced" means
an orbsdk probe measured it again on hardware; "predecessor" means the number is still only as good
as the predecessor overlay's measurement and has not been re-taken here.

| constant | probe | log | status |
|---|---|---|---|
| `STAT_MODE` 0x08, `STAT_NLINK` 0x0a, `STAT_UID` 0x0c, `STAT_ATIM` 0x18 | tests/g1-smoke `dump_raw` (raw buffer, 0xAA fill) | g1-smoke-freebsd11-2026-09-21.klog `raw file/dir/newdir` | **reproduced** — mode and atim bracket the 16 bytes between |
| `STAT_SIZE` 0x48 | tests/g1-smoke `check_filesystem` + layout line | same log, `file_size`, `layout` | **reproduced** |
| `STAT_BLOCKS` 0x50 | tests/g1-smoke `dump_raw` (u64@50) | g1-smoke-measure-2026-09-21.klog `raw …` | **reproduced** — 512-byte units, 4096 B file = 8 |
| `DATA_ST_DEV`, `DATA_ST_INO`, `DATA_ST_NLINK` = 0 | tests/g1-smoke `dump_raw` | same log, `raw …` bytes 0x00-0x0b | **reproduced** (doc-5) |
| `st_atime` is not an access time on `/data` | tests/g1-smoke `stat.atime`: write, stat, 1.1 s, read a byte, stat again | g1smoke-ORBS00007-atime-1537-20260923, `stat.atime` | **measured 2026-09-23**: atime did not move, and sits 195326 s BEHIND mtime — stale, not frozen. Mesa's multi-file LRU would collect one file per pass instead of a tenth; not reached by anything shipped here, so latent (doc-5, ORB-81) |
| `sysconf(_SC_NPROCESSORS_*)` = 8, over `sysctl(CTL_HW, HW_NCPU)` | tests/g1-smoke `m.cpus` | g1smoke-ORBS00007-utf8-at-cpus-1458-20260923, `m.cpus` | **measured 2026-09-23**: so sysctl works, contrary to docs/survey-2026-09-20.md. The aux-vector path cannot be what answered — orbsdk's crt never sets `__elf_aux_vector`, so `_elf_aux_info` returns ENOSYS (ORB-78) |
| `openat` is unusable, whatever the path | tests/g1-smoke `openat dir`, relative and absolute through a real dirfd | g1smoke-ORBS00007-atime-1537-20260923, `openat dir` | **measured 2026-09-23**: both give EPERM, so libkernel's `_openat` refuses outright rather than refusing a dirfd. Nothing can be built on it (ORB-67, ORB-82) |
| libkernel's `chmod` and `utimes` **work**, so `std::filesystem`'s `permissions()`, `last_write_time(p, t)` and `remove_all()` all work | tests/g1-smoke `fs perms`, `fs time`, `fs rmall`: set 0400 and read the mode back with `stat`, set a timestamp 10^9 s from the epoch and read it back, remove a two-level tree | g1smoke-ORBS00007-fs82-2154-20260923, `fs perms` / `fs time` / `fs rmall` | **measured 2026-09-23**: mode 0400, time delta **0 s**, 3 entries removed, no error on any of the three. ⚠ This was the open question of ORB-82, because `openat` is an export too and refuses everything: an export is not a working call here, and these two are. `permissions()` and `last_write_time()` run on orbis_paths.cpp's `fchmodat`/`utimensat` restricted to `AT_FDCWD`; `remove_all()` runs on the `directory_iterator` walk that `-DREMOVE_ALL_USE_DIRECTORY_ITERATOR` selects, never touching `openat` or `unlinkat` (ORB-82) |
| libkernel has **302** syscall sites, each a per-number stub; no generic `syscall(2)` shim; `libc.sprx` and `libSceLibcInternal.sprx` issue **zero** syscalls | disassembly of modules read off the console, firmware 11.00 — searched 112 620 lines for the argument-shift chain `%rsi→%rdi` + `%rdx→%rsi` + `%rcx→%rdx` in a 7-instruction window | host-side, no console run | **measured 2026-09-23.** Every prelude is `movq $NR, %rax; movq %rcx, %r10; syscall`, so a function's syscall number is an immediate. ⚠ Zero matches for the shift chain, which is why a moved argument register can be attributed to the function rather than to a shared shim — and it corroborates from the outside the rule that `runtime/libc/check-archive.sh` enforces from the inside: the syscall instruction is libkernel's alone (ORB-84, ORB-85) |
| `sceKernelGetModuleInfoFromAddr` writes **424** bytes of its third argument, `…ForUnwind` **304** | sigprobe over `libkernel.sprx`, firmware **11.00**, sha256 `b3e1391…` — 14 and 10 stores, all zero, contiguous with no gap, widths 32 and 8 | host-side, no console run; reproduce with `sigprobe probe <module> x=0x2ca90 --json --kernel-arity <from syscalls.master>` | **measured 2026-09-23.** ⚠ 424 disagrees with **352** computed from `ps4dev/ps4sdk`'s Unlicense `SceKernelModuleInfo` (`size_t` + `char[256]` + 4×16 + `uint32_t` + `uint8_t[20]`). Not settled: a later firmware, or a larger struct than that header describes. ⚠ And these are ACCESSES, not struct members — an unrolled memset, whose useful fact is the extent. ForUnwind's last store overlaps the previous one (272-304 against 256-288), which is the memset tail for a remainder that is not a multiple of 32 (ORB-84) |
| `ETIMEDOUT` 60 | tests/g1-smoke `check_condition_variable`, run without the overlay's cv rebuild | same log, `cv timeout after 120 ms` | **reproduced, indirectly**: libc++ compiled against 60 times out correctly |
| `STACK_DEFAULT` 65536 | tests/g1-smoke `check_threads` | same log, `stack` | **reproduced** |
| `STACK_MAIN` 2097152 | tests/g1-smoke `measure_predecessor_numbers` | g1-smoke-measure-2026-09-21.klog `m.stack` | **reproduced** |
| `STACK_MIN` 16384 | same | g1-smoke-page-2026-09-21.klog `m.stackmin` | **measured, predecessor was wrong**: 2048 through 16383 return EINVAL (doc-8) |
| pthread attr sizes ≥ 8 (header state) | tests/g1-smoke `check_threads` | same log, `sizes` | **reproduced** |
| `CLOCKID_*` | same | g1-smoke-measure-2026-09-21.klog, g1-smoke-page-2026-09-21.klog `m.clock` | **reproduced**; id 4 newly asserted as MONOTONIC. The 14.96% measurement is still the predecessor's |
| `SS_*`, `SA_SIGINFO`, `STACK_T_*` | same, raw libkernel `sigaltstack` | g1-smoke-measure-2026-09-21.klog `m.stack_t`, `m.ss_disable`, `m.siginfo` | **reproduced** |
| `SA_ONSTACK` 0x1 | tests/g1-smoke `probe_sa_onstack` | g1-smoke-structs-2026-09-21.klog `s.onstack` | **reproduced** — the handler's sp is inside the alternate stack |
| `SIG*` numbers | tests/g1-smoke `probe_signal_numbers` + the kernel's crash report | g1-smoke-signum-2026-09-21.klog `s.signum`, `signal: 12 (SIGSYS)` | **measured; the header is Linux's, the kernel FreeBSD's** (doc-8, ORB-34) |
| `SIG_BLOCK/UNBLOCK/SETMASK` 1/2/3 | tests/g1-smoke `probe_sigmask_how` | g1-smoke-how-2026-09-21.klog `s.how` | **measured; the header and libc.a use Linux's 0/1/2** (doc-8, ORB-34) |
| the ORB-34 correction (sysroot/headers/signal.h, liborbsdk-signal.a) | tests/g1-smoke `check_signal_fix` | g1-smoke-signal-fix-2026-09-21.klog `sig.*`, `s.how` | **verified**: SIGUSR1 by name reaches its handler as 30, a mask round-trips, signal() installs SA_RESTART 0x2, SIGRTMIN+5 is addable |
| `SIGACTION_*`, `SIGSET_SIZE`, `RUSAGE_*`, `TIMEVAL/TIMESPEC_SIZE`, `KEVENT_SIZE`, `POLLFD_*`, `IOVEC_*`, `SOCKADDR_FAMILY` | tests/g1-smoke `measure_structs.cpp` | g1-smoke-structs-2026-09-21.klog, g1-smoke-signum-2026-09-21.klog `s.*` | **measured** (ORB-9) |
| `PROT_RW`, `MAP_PRIVATE_ANON` | same, `sceKernelMmap` | g1-smoke-measure-2026-09-21.klog `m.mmap` | **reproduced** — Linux's 0x22 is refused |
| libkernel `_umtx_op` semantics (compare-and-wait, timeout, wake) | tests/g1-smoke `probe_umtx` | g1-smoke-structs-2026-09-21.klog `s.umtx` | **reproduced**. The raw syscall 454 is out of scope; the CTS A/B is still predecessor (ORB-35) |
| `DIRECT_GRANULE` 16 KiB | tests/g1-smoke `direct_memory_probe_last` | g1-smoke-dmem-2026-09-21.klog `d.*` | **measured**: 4 KiB length, alignment or offset is refused with EINVAL; 16 KiB is accepted everywhere |
| `DIRECT_ALIGN` 2 MiB | — | — | [SONY] the sample allocator's convention (orbis-compat src/orbis_mmap.cpp). Not a kernel limit, see `DIRECT_GRANULE` |
| `PAGE_SIZE` 16 KiB | tests/g1-smoke `page_granularity_last` | g1-smoke-page-2026-09-21.klog, last line | **measured, now [KERNEL]**: a write 4 KiB past a 4 KiB read-only range faulted (doc-8) |

The negative control that proves the stat-family probes can fail is g1-smoke-negative-2026-09-21.klog.

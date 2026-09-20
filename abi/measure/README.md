# Measured evidence

Raw data behind the decisions in `.backlog/decisions/` and the phases in `plan.md`. Nothing here is a
build input. It is kept so that a claim can be checked without repeating the work that produced it.

| file | what it is | supports |
|---|---|---|
| `libkernel-exports.json` | The export table of `libkernel.prx`, from ps4libdoc | decision-4, decision-9 |
| `libscelibcinternal-exports.json` | The export table of `libSceLibcInternal.prx`, from ps4libdoc | decision-4 (the C.2 fallback) |
| `openorbis-v0.5.4-filelist.txt` | Every path in the OpenOrbis v0.5.4 release | decision-7, decision-8 |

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

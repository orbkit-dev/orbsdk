# The PlayStation 4 ABI, as measured

Generated from `orbis_abi.h` by `gen-abi-md.py`. **Do not edit.** Change the header; the
header is what the compiler checks, and this file is a view of it.

Every number here was measured on the console or read out of a disassembly. None of it is
taken from a header that was already suspected of lying. The header carries the date and the
method for each one; this table carries the values.

## [KERNEL] struct stat

| constant | value | |
|---|---|---|
| `ORBIS_ABI_STAT_DEV` | `0x00` (0) | uint32 |
| `ORBIS_ABI_STAT_INO` | `0x04` (4) | uint32 |
| `ORBIS_ABI_STAT_MODE` | `0x08` (8) | uint16 — 16-bit mode_t, the whole defect |
| `ORBIS_ABI_STAT_NLINK` | `0x0a` (10) | uint16 |
| `ORBIS_ABI_STAT_UID` | `0x0c` (12) | uint32 |
| `ORBIS_ABI_STAT_GID` | `0x10` (16) | uint32 |
| `ORBIS_ABI_STAT_RDEV` | `0x14` (20) | uint32 |
| `ORBIS_ABI_STAT_ATIM` | `0x18` (24) | timespec { int64 sec, int64 nsec } |
| `ORBIS_ABI_STAT_MTIM` | `0x28` (40) |  |
| `ORBIS_ABI_STAT_CTIM` | `0x38` (56) |  |
| `ORBIS_ABI_STAT_SIZE` | `0x48` (72) | int64 |
| `ORBIS_ABI_STAT_BLOCKS` | `0x50` (80) | int64 |
| `ORBIS_ABI_DATA_ST_DEV` | `0` |  |
| `ORBIS_ABI_DATA_ST_INO` | `0` |  |
| `ORBIS_ABI_DATA_ST_NLINK` | `0` |  |

## [KERNEL] struct dirent

| constant | value | |
|---|---|---|
| `ORBIS_ABI_DIRENT_FILENO` | `0` |  |
| `ORBIS_ABI_DIRENT_FILENO_SIZE` | `4` |  |
| `ORBIS_ABI_DIRENT_RECLEN` | `4` |  |
| `ORBIS_ABI_DIRENT_TYPE` | `6` |  |
| `ORBIS_ABI_DIRENT_NAMLEN` | `7` |  |
| `ORBIS_ABI_DIRENT_NAMLEN_SIZE` | `1` |  |
| `ORBIS_ABI_DIRENT_NAME` | `8` |  |
| `ORBIS_ABI_DIRENT_SIZE` | `264` |  |

## [SONY] memory

| constant | value | |
|---|---|---|
| `ORBIS_ABI_DIRECT_ALIGN` | `0x200000` (2097152) | 2 MiB |
| `ORBIS_ABI_PROT_RW` | `3` |  |
| `ORBIS_ABI_MAP_PRIVATE_ANON` | `0x1002` (4098) |  |

## [KERNEL] the page

| constant | value | |
|---|---|---|
| `ORBIS_ABI_PAGE_SIZE` | `0x4000` (16384) |  |
| `ORBIS_ABI_DIRECT_GRANULE` | `0x4000` (16384) |  |

## [LOADER] static TLS

| constant | value | |
|---|---|---|
| `ORBIS_ABI_TLS_OFFSET_ALIGN` | `32` |  |

## [KERNEL] clock ids

| constant | value | |
|---|---|---|
| `ORBIS_ABI_CLOCKID_REALTIME` | `0` |  |
| `ORBIS_ABI_CLOCKID_VIRTUAL` | `1` |  |
| `ORBIS_ABI_CLOCKID_PROF` | `2` |  |
| `ORBIS_ABI_CLOCKID_MONOTONIC` | `4` |  |

## [KERNEL] threads

| constant | value | |
|---|---|---|
| `ORBIS_ABI_STACK_DEFAULT` | `65536` |  |
| `ORBIS_ABI_STACK_MAIN` | `2097152` |  |
| `ORBIS_ABI_STACK_MIN` | `16384` | first size setstacksize accepts, 2026-09-21; doc-8 |

## [KERNEL] signals

| constant | value | |
|---|---|---|
| `ORBIS_ABI_SS_ONSTACK` | `0x0001` (1) |  |
| `ORBIS_ABI_SS_DISABLE` | `0x0004` (4) | Linux says 2 |
| `ORBIS_ABI_SA_ONSTACK` | `0x0001` (1) | Linux says 0x08000000 |
| `ORBIS_ABI_SA_SIGINFO` | `0x0040` (64) | Linux says 4; at Linux's value handlers lose siginfo |
| `ORBIS_ABI_SIG_BLOCK` | `1` |  |
| `ORBIS_ABI_SIG_UNBLOCK` | `2` |  |
| `ORBIS_ABI_SIG_SETMASK` | `3` |  |
| `ORBIS_ABI_STACK_T_SIZE` | `24` |  |
| `ORBIS_ABI_STACK_T_SS_SP` | `0` |  |
| `ORBIS_ABI_STACK_T_SS_SIZE` | `8` |  |
| `ORBIS_ABI_STACK_T_SS_FLAGS` | `16` |  |

## [KERNEL] signal numbers

| constant | value | |
|---|---|---|
| `ORBIS_ABI_SIGEMT` | `7` |  |
| `ORBIS_ABI_SIGBUS` | `10` |  |
| `ORBIS_ABI_SIGSYS` | `12` | measured: the crash report |
| `ORBIS_ABI_SIGURG` | `16` |  |
| `ORBIS_ABI_SIGSTOP` | `17` | measured: sigaction refuses it |
| `ORBIS_ABI_SIGTSTP` | `18` |  |
| `ORBIS_ABI_SIGCONT` | `19` | measured: sigaction accepts it |
| `ORBIS_ABI_SIGCHLD` | `20` |  |
| `ORBIS_ABI_SIGTTIN` | `21` |  |
| `ORBIS_ABI_SIGTTOU` | `22` |  |
| `ORBIS_ABI_SIGIO` | `23` |  |
| `ORBIS_ABI_SIGXCPU` | `24` |  |
| `ORBIS_ABI_SIGXFSZ` | `25` |  |
| `ORBIS_ABI_SIGWINCH` | `28` |  |
| `ORBIS_ABI_SIGINFO` | `29` |  |
| `ORBIS_ABI_SIGUSR1` | `30` |  |
| `ORBIS_ABI_SIGUSR2` | `31` |  |

## [KERNEL] structs libkernel writes

| constant | value | |
|---|---|---|
| `ORBIS_ABI_SIGACTION_SIZE` | `32` |  |
| `ORBIS_ABI_SIGACTION_FLAGS` | `8` |  |
| `ORBIS_ABI_SIGACTION_MASK` | `12` |  |
| `ORBIS_ABI_SIGSET_SIZE` | `16` |  |
| `ORBIS_ABI_RUSAGE_SIZE` | `144` |  |
| `ORBIS_ABI_RUSAGE_STIME` | `16` |  |
| `ORBIS_ABI_RUSAGE_MAXRSS` | `32` |  |
| `ORBIS_ABI_TIMEVAL_SIZE` | `16` |  |
| `ORBIS_ABI_TIMESPEC_SIZE` | `16` |  |
| `ORBIS_ABI_KEVENT_SIZE` | `32` | FreeBSD 11; 12 grew it to 64. Layout below |
| `ORBIS_ABI_KEVENT_IDENT` | `0` | uintptr |
| `ORBIS_ABI_KEVENT_FILTER` | `8` | int16 |
| `ORBIS_ABI_KEVENT_FLAGS` | `10` | uint16 |
| `ORBIS_ABI_KEVENT_FFLAGS` | `12` | uint32 |
| `ORBIS_ABI_KEVENT_DATA` | `16` | intptr |
| `ORBIS_ABI_KEVENT_UDATA` | `24` | void * |
| `ORBIS_ABI_POLLFD_SIZE` | `8` |  |
| `ORBIS_ABI_POLLFD_REVENTS` | `6` |  |
| `ORBIS_ABI_IOVEC_SIZE` | `16` |  |
| `ORBIS_ABI_IOVEC_LEN` | `8` |  |
| `ORBIS_ABI_SOCKADDR_FAMILY` | `1` | byte 0 is sa_len |

## [KERNEL] the signal frame

| constant | value | |
|---|---|---|
| `ORBIS_ABI_UC_MCONTEXT` | `0x40` (64) |  |
| `ORBIS_ABI_UC_RIP` | `0xe0` (224) |  |
| `ORBIS_ABI_UC_FPSTATE` | `0x140` (320) |  |
| `ORBIS_ABI_MCONTEXT_SIZE` | `0x480` (1152) | the kernel's mc_len |
| `ORBIS_ABI_UCONTEXT_SIZE` | `0x500` (1280) | the siginfo_t follows |

---

Raw evidence — export tables and file listings — is in `measure/`.

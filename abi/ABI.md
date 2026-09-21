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
| `ORBIS_ABI_STACK_T_SIZE` | `24` |  |
| `ORBIS_ABI_STACK_T_SS_SP` | `0` |  |
| `ORBIS_ABI_STACK_T_SS_SIZE` | `8` |  |
| `ORBIS_ABI_STACK_T_SS_FLAGS` | `16` |  |

---

Raw evidence — export tables and file listings — is in `measure/`.

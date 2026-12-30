---
id: doc-38
title: 'How a program ends: exit and the crash report'
type: reference
created_date: '2026-12-30 19:00'
---
**Status: `exit(0)` ends a title without a crash report on both consoles, measured with OpenGothic on 2026-12-30.**

## What happens

The kernel answers `_exit` of a title with SIGSYS. The program is over by then, but the console writes a crash
report and shows an error. So every successful program looked like a crash (doc-4, section 3).

The system ends a title without that when the title asks for it with `sceSystemServiceLoadExec("exit", NULL)`.
RetroArch's port has done so on the PlayStation 4 since August 2026.

The libc's `exit` now makes this call as its last step (`runtime/libc/src/orbis_exit.c`, called from
`runtime/libc/patches/0001-exit.patch`):

1. the destructors of `thread_local` objects, then `atexit` handlers and static destructors, then the flush of stdio,
   all as before;
2. for status 0, the call above. It does not return when it works;
3. for another status, or when the call returns, libkernel's `_exit`, as before.

A program that fails therefore still leaves a report. `_exit`, `_Exit`, `quick_exit` and `abort` are not changed.

## What was measured

| console | program | log |
|---|---|---|
| PlayStation 4 | OpenGothic, left through its menu | `the game returned 0`, `Kill for LoadExec(0x55) => 0`, no signal |
| PlayStation 5, firmware 13.60 | OpenGothic, end of its benchmark | `the game returned 0`, `Kill for LoadExec(0x636) => 0`, no signal |

On both, the user saw no error. After the title ends, the system tries to start a program named `exit` and logs
`processSpawn() error: 0x80aa001a`. That line belongs to this way of ending and is not a fault.

Not measured: `exit` with another status, and `exit` from a thread that is not the main one.

## What it costs

Every program that reaches `exit` imports `libSceSystemService`. It is on the standard link line, as needed, beside
`libSceRandom` and `libSceSysmodule` (`scripts/build-sysroot.sh`).

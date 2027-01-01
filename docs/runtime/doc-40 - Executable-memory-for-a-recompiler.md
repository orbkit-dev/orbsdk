---
id: doc-40
title: 'Executable memory for a recompiler: what the console grants, and the allocator over it'
type: guide
created_date: '2026-12-31'
---

`runtime/liborbis/src/orbis_jit.c` gives a recompiler memory that it can write and run. RetroArch's cores use it. This
text was in the source file and its header until 2026-12-31. All measurements are from the PlayStation 4.

## What the kernel grants

| request | result |
|---|---|
| `sceKernelMapDirectMemory` with read, write and execute | `0x8002000d`, `EACCES`: understood and refused |
| the same with read and write, then `sceKernelMprotect` to `0x07` | granted, and code runs |
| `sceKernelJitCreateSharedMemory` and its family | not exported by `libkernel`, only by the modules of system processes |
| a reservation without memory behind it | not possible: direct memory is physical pages |

So the memory is writable and executable for its whole life. A recompiler that toggles the protection must have that
turned off, and one that reserves a gigabyte must ask for what it uses.

**A protection that is granted is not proof.** `sceKernelQueryMemoryProtection` reports what a range was mapped with. It
answered `0x03` for sixteen ranges of sixteen that were running code (2026-08-23). The allocator therefore writes six
bytes of code and calls them. Memory that does not execute ends the process there, which is why the log line comes first.

## Why one allocator

- paraLLEl-RSP mapped 64 MiB for each load of the core, and a module's destructors do not run. The fourth load failed with
  `0x80020023`, `EAGAIN` (2026-08-25).
- Play! mapped one page for each compiled block. Pages are 16 KiB, a game makes thousands of blocks, and the game ran at 3
  to 5 frames per second until the kernel had none left.

An arena starts at 16 MiB and `ORBIS_JIT_ARENA_MB` changes that. It is divided into blocks, and freed blocks are joined.

## Reach

x86-64 code calls and jumps with a signed 32-bit displacement, so generated code must be within 2 GiB of the module.
`ORBIS_JIT_NEAR_TEXT` searches for free address space there. The module is taken to be up to 256 MiB on each side of a
function in it; the largest one built had 50 MiB. `MAP_FIXED` replaces what is mapped, and this kernel has no
`MAP_FIXED_NOREPLACE`, so `sceKernelVirtualQuery` is asked first. The PlayStation 4 loads a program at `0x400000`, so the
search below it stops at address 0.

## Memory that the program already has

mupen64plus, flycast and melonDS have their code cache as a static array, and `orbis_jit_protect` makes that executable.

- The kernel works in 16 KiB, and an array can start in the middle of a page, so the range is rounded outwards.
- flycast has three caches, so each range has its own result.
- melonDS asks for two ranges that overlap: 128 MiB each, 224 KiB apart (2026-09-01). The second takes the first one's
  result, because the test code must not be written over generated code.
- The loader does not make all of a large `.bss` writable. swanstation failed with `SEGV_ACCERR` on the first write to a
  49 MiB array. The same call repairs that.

## `mprotect`

A program that is not written for a console asks for executable memory with `mprotect`. The SDK's own version
(`runtime/libc-fixes/src/orbis_mprotect.c`) makes that work without a change in the program:

- **A request with `PROT_EXEC`** makes the range readable, writable and executable, rounded outwards to 16 KiB. Recompilers count in
  pages of 4 KiB.
- **A later request that takes a right away is answered with success and does nothing**, except `PROT_NONE`. Two blocks of code can
  share a page, and the first would stop running while the second is written.
- **`PROT_NONE` is rounded inwards**, to whole pages of 16 KiB, and does nothing when there is none. SwanStation puts a guard of 4 KiB
  before its code. The console took the whole page, and the first write of code ended the program (PlayStation 4, 2027-01-01).

It writes no test code, because the range can hold a program's code already. `orbis_jit_alloc` stays for memory that must be near the
module, or that comes and goes in small blocks.

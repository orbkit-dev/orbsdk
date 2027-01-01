---
id: doc-33
title: 'The runtime on the PlayStation 5: what is shared, what differs and what is assumed'
type: guide
created_date: '2026-12-29 18:00'
---
**Status: runs on a PS5 on firmware 13.60 (2026-12-29).** `tests/prospero-runtime` passes its 14 checks there:
`abi/measure/prospero-runtime-2026-12-29.klog`. Section 3 has what is still assumed.

The C library, libc++, libc++abi, libunwind, `liborbsdk-overrides` and `liborbis` are built from the sources of the
PS4 with `ORBSDK_TARGET=prospero`. The order is doc-10's: sysroot, libc, runtimes.

## 1. What differs

| | PS4 | PS5 | why |
|---|---|---|---|
| libkernel's declarations | orbabi, through `runtime/include/orbis_system.h` | the same, and two structures of the PlayStation 4 that orbabi does not have for this console | decision-32 |
| members of `liborbis` | 7 | 7 | |
| memory type for the CPU's direct memory | `0` | `0x0b` | section 2 |
| buffer of `sceKernelGetAppInfo` | `0x48` bytes | `0x58` bytes | orbabi; the PS4's structure would overflow |
| default link | | `--hash-style=sysv`, `-lorbsdk-need-libc` | doc-31, and below |
| `sce_module/` | `libc.prx`, `libSceFios2.prx` | `libc.prx` | doc-29 section 6 |

The patch of libc++'s `copy_file` tests `__ORBSDK__`, because neither console has the functions it avoids.

**`-lorbsdk-need-libc` is a stub with one name**, `Need_sceLibcInternal`, under the name of Sony's C library. The
whole stub would answer for each function that our C library does not have, and the program would then run with two C
libraries without a word from the linker. `tests/prospero-runtime/check.sh` has a control for that.

**A pointer to `_DYNAMIC`** is in every program with our C library: FreeBSD's `__init_elf_aux_vector` tests it for
zero. `prospero-elf` writes the dynamic array anew, so it moves that pointer too. A pointer to anything else in the
linker's tables stays an error.

**The configuration files pass `-l` and `-L` through `-Wl`, for both consoles.** Written as `$-lname`, an option after
the inputs, they made the driver of clang 22.1.8 crash at random while it built the linker's command line
(`ArgList::GetOrMakeJoinedArgString`): 8 of 120 links for the PS5, and only with few other arguments. The PS4's file
had the same form and did not crash in 120. With `-Wl` neither did, and the linked files are the same.

## 2. Read from the system software 13.60, not measured

The constant in the argument's register immediately before a call, for the calls where one instruction sets it:

| call | constants |
|---|---|
| `sceKernelAllocateDirectMemory`, memory type, 56 calls | `0xc` 26, `0xb` 9, `0x3` 4, `0` 1, not constant 16 |
| `sceSysmoduleLoadModule` and its internal form | `0xba` in 15 programs and libraries |

- The four calls with `0x3` are in the libraries of `sceGnm`, the PS4's graphics interface.
- `0xba` is `libSceRandom` on the PS4. The same number is used on the PS5 by programs that need that library.

## 3. Measured on the console

**Memory types**, one pass over 4 MiB of direct memory mapped for the CPU, in 8-byte steps:

| type | write | read | |
|---|---|---|---|
| `0x0` | 0.36 ms | 0.23 ms | cached |
| `0x3` | 0.15 ms | 83 ms | not cached for reading |
| `0xa` | | | allocated, but mapping it for the CPU fails with `0x8002000d` |
| `0xb` | 0.40 ms | 0.25 ms | cached; what the runtime uses |
| `0xc` | 0.31 ms | 0.20 ms | cached |

`0xb` and `0xc` differ less than two runs do. The PS4's `0` works too.

**`sceKernelVirtualQuery`** has the PS4's structure:

- `0x10` is the offset in direct memory and `0x1c` the memory type.
- The flags at `0x20`: bit 0 flexible, bit 1 direct, bit 2 stack, bit 4 committed. A reserved range has none.
- Sizes from `0x40` to `0x100` are accepted; it writes that many bytes, `0x48` at most.
- For an address in no mapping it returns `0x8002000d`. With 1 as the second argument it describes the next mapping.

**`sceKernelGetAppInfo`** writes `0x58` bytes, with the title id at `0x10`.

**The program's code is mapped with protection 4**, execute only.

**Reading a directory needs a buffer of `0x10000` bytes**, which is the `st_blksize` of `/data`. With `0x200`,
`0x4000` and `0x8000` bytes `getdirentries` fails with `EINVAL`. FreeBSD's `opendir` takes one page, `0x4000`, so
patch 0003 of the libc takes a block there. The entries have the layout of the sysroot's `struct dirent`, and the
last one is padded to the end of the block.

The other structures of the kernel are in doc-34. Still taken over from the PS4 without a measurement: jemalloc's
carve-out sizes (doc-25).

## 4. Three things libkernel does not do for our C library

**stdout.** Descriptors 0 to 2 are open on a character device that accepts everything and shows nothing.
`runtime/libc-fixes/src/orbis_stdout.c` defines `write` and `writev` for the PS5 and sends what goes to 1 and 2 to
the debug channel, as long as the descriptor is still that device. `isatty(1)` is 0, so stdout is fully buffered, and
a program that crashes loses what it did not flush. `dup2` onto 1 fails with `EPERM`, as on the PS4.

**Destructors of `thread_local` objects.** Two causes, one behind the other, the same on both consoles:

1. FreeBSD's `libthr` calls `__cxa_thread_call_dtors` at the end of a thread. Threads here are libkernel's, which does
   not know it. The wrapper of `pthread_create` sets a key whose destructor calls it.
2. The libc then skipped each destructor, because it asks the loader whether the module is still loaded, and
   `_rtld_addr_phdr` says no for every address. `runtime/libc/patches/0007` drops the question. This is also what
   destroys the main thread's objects, in `exit()`.

**malloc's cache of a thread.** `libthr` also calls `_malloc_thread_cleanup`, and libkernel does not. Without it 400
short threads on the PS4 left 51 MB behind, about 128 KiB each. The same key's destructor calls it, after the first.

`tests/thread-local` shows all of this on either console.

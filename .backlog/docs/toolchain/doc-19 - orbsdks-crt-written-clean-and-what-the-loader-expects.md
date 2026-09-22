---
id: doc-19
title: 'orbsdk''s crt: written clean, and what the loader expects'
type: specification
created_date: '2026-09-22 13:30'
---


ORB-36. Written under the clean-room rule (CLAUDE.md) by a fresh agent; what it was given and forbidden is recorded below.


## What was built

| file | what |
|---|---|
| `runtime/crt/start.S` | `_start`, the executable's `e_entry`: clears `%rbp`, aligns the stack to 16, calls `__orbsdk_start(ap, cleanup)` |
| `runtime/crt/crt1.c` | the process parameters (`.data.sce_process_param`, the libc, memory and filesystem parameters), `__dso_handle = 0`, and `__orbsdk_start`, which since ORB-57 does what FreeBSD's static `crt1` does: `environ` and `__progname` if the loader left them null, `atexit` for `.fini_array`, then `.preinit_array` and `.init_array`, then `exit(main(...))` |
| `runtime/crt/crtlib.c` | the module parameters (`.data.sce_module_param`), `__dso_handle = &__dso_handle`, `_init` (DT_INIT), `_fini` (DT_FINI) and the exported `__orbsdk_module_init` |
| `runtime/crt/build.sh` | compiles `crt1.o` (start.S + crt1.c, `ld.lld -r`) and `crtlib.o` with the pinned clang, freestanding; extra `-D` knobs build probe variants |
| `runtime/crt/check-elf.sh` | host check of a linked image against the contract below |

`scripts/build-runtimes.sh` calls `runtime/crt/build.sh` into `build/prefix/lib/crt`, and
`scripts/build-sysroot.sh` copies `crt1.o` and `crtlib.o` into `<sysroot>/usr/lib` as before. There is
no `crti.o`/`crtn.o`: nothing on the link line named them, the linker script's `.init`/`.fini` are
empty, and the start path does not need them (musl calls `_init`, which resolves to libc.a's weak
no-op). The transitional crt (`runtime/libc-fixes/crt`) and `runtime/libc-fixes/test/crt_abi.sh` were
removed with `git rm` without being opened.

All four source files are BSD-2-Clause.

## The contract

**Executable.** The loader enters at `_start` with `%rdi = ap` (`*(int *)ap` is argc, `ap + 1` is
argv) and `%rsi = cleanup`, the convention of FreeBSD's amd64 `_start`. `__orbsdk_start` copies argv
(argc bounded to 0..256) into a frame laid out as musl expects: argv, NULL, an empty environment
(NULL), then an aux vector with `AT_PAGESZ = 0x4000` and `AT_NULL`. It calls
`__libc_start_main(main, argc, vec, 0, 0, 0)`, which never returns. That function (libc.a,
`__libc_start_main.lo`) runs `__init_libc` (environ, progname, `__init_ssp`; it does not call
`__init_tls` in this libc.a), then `__libc_start_init` (`_init`, then `.init_array` forward, once),
then `main`, then `exit` (atexit handlers, `.fini_array` in reverse, `_fini`, stdio flush, `_Exit`).
The crt itself walks nothing. `cleanup` is not registered with `atexit` (FreeBSD does register it for
dynamic programs); whether it should be is left to ORB-18.

For ORB-18: FreeBSD's `__libc_start1(argc, argv, env, cleanup, main)` takes exactly what
`__orbsdk_start` already has in hand, so the switch is one call and the removal of the argv copy.

**Module.** The loader applies relocations, calls `DT_INIT` = `_init` at load and `DT_FINI` = `_fini`
at `sceKernelStopUnloadModule`, never calls `module_start` and does not walk `.init_array` (facts
given, measured earlier by the project). `_init` and `__orbsdk_module_init` both call one
`run_constructors`, which walks `.init_array` forward behind an atomic flag, so constructors run at
most once whichever is called first or however often. `_fini` runs only if constructors ran, only
once: the module's own musl atexit list (`__funcs_on_exit`, weak, present only if something
registered a handler, e.g. a C++ static's destructor) and then `.fini_array` in reverse, the order of
musl's `exit` and of FreeBSD's `crtbegin.c` (`__cxa_finalize` first). The atexit part is new
behaviour: C++ static destructors of a module now run at unload. The module's `e_entry` is 0, as in
working modules; the `cannot find entry symbol _start` warning at module link stays.

`__orbsdk_module_init` is `int32_t (void)`, returns 0, default visibility. Exports of a module come
from `.symtab` globals (create-fself); `.dynsym` of a working module lists none of the program's
functions, yet `sceKernelDlsym` finds them.

## What each part is based on

| part | basis |
|---|---|
| `_start` | FreeBSD `lib/csu/amd64/crt1_s.S` (BSD-2-Clause, fetched from freebsd-src main): the `(ap, cleanup)` convention, argc as a 32-bit read, `.cfi_undefined %rip`. The stack alignment is the SysV ABI's. |
| handover to libc | musl v1.1.24 `src/env/__libc_start_main.c` (MIT, local clone) and the disassembly of libc.a's own `__libc_start_main.lo`, `exit.lo`, `atexit.lo`, `__stack_chk_fail.lo` (the SDK's libc, members other than crt). |
| `__dso_handle` | FreeBSD `lib/csu/common/crtbegin.c`: 0 in an executable, its own address in a shared object. |
| module `_init`/`_fini` order | FreeBSD `crtbegin.c` (SHARED: `__cxa_finalize` then dtors) and musl `src/exit/exit.c` (atexit, then `.fini_array` reverse). |
| process / libc / mem / fs parameter layout and values | measured: hexdump and relocations of `.data.sce_process_param` and `.data.rel.ro` in the smoke test built with the transitional crt, plus that build's symbol table for the names (`_sceLibcParam`, `_sceKernelMemParam`, `_sceKernelFsParam`, `sceLibcMallocReplace`, `sceLibcNewReplace`, `sceLibcMallocReplaceForTls`, `sceLibcHeapSize`, `sceLibcHeapExtendedAlloc`). Public documentation (psdevwiki) was not reachable (HTTP 403), so fields without a measured meaning are named `unknown_*`. |
| module parameter | measured: hexdump of `.data.sce_module_param` in the smoke test's module. |
| section placement | `sysroot/ldscripts/orbis.ld` and doc-9; the libc/mem/fs parameters and replace tables are put in `.data.rel.ro`, where the working executable had them. |

## Measurements (host)

Baseline: the smoke test built in this worktree with the transitional crt, before any change.

- `.data.sce_process_param`, 0x50 bytes, page-aligned, first in the RW segment:
  `size 0x50 · "ORBI" · 3 · sdk 0x04508101 (in the ELF; see below) · 4 × null · libc → _sceLibcParam · mem → _sceKernelMemParam · fs → _sceKernelFsParam`.
- `_sceLibcParam`, 0x90 bytes in `.data.rel.ro`: `size 0x90 · u32 12 · u32 1`; pointers at 0x10 (a
  local `sceLibcHeapSize` = `SIZE_MAX`), 0x20 (a local `sceLibcHeapExtendedAlloc` = 1), 0x30
  (malloc replace table), 0x38 (new replace table), 0x60 (malloc replace for TLS); every other slot null.
- Replace tables (no longer carried, see AC4): `size 0x70 · 1` (malloc), `size 0x70 · 2` (new), `size 0x38 · 1` (TLS), function
  slots all null. `_sceKernelMemParam`: `size 0x30`, rest null. `_sceKernelFsParam`: `size 0x10`, rest null.
- Module: `.data.sce_module_param`, 0x18 bytes: `size 0x18 · 0x3c13f4bf · 1 · 0x01000051`.
- `PT_INTERP` `/libexec/ld-elf.so.1` comes from the clang driver's `-dynamic-linker`, which survives
  `-nostdlib` (doc-3); a crt that also carries `.interp` doubles the string, so this one does not.
- libc.a's `__init_libc` does not call `__init_tls`; the baseline links the weak no-op `__init_ssp`
  (`__stack_chk_fail.lo` is not extracted), so nothing writes `%fs:0x28` at start.

After the change (`runtime/crt/check-elf.sh`):

    ok  g1smoke.elf: e_entry 0xadaa0 = _start; .data.sce_process_param at 0x10c000, 0x50 bytes, ORBI
    ok  g1smoke.elf: .init_array at 0x103c40, one walker <libc_start_init>
    ok  g1mod.elf: .data.sce_module_param at 0x84000, 0x18 bytes; DT_INIT = _init, DT_FINI = _fini; __orbsdk_module_init exported
    ok  g1mod.elf: .init_array at 0x77e78, one walker <run_constructors>
    ok  hello: e_entry 0x4e350 = _start; ... one walker <libc_start_init>
    ok  triangle: e_entry 0x7e99f0 = _start; ... one walker <libc_start_init>
    ok  Gothic2Notr.elf: e_entry 0xccdde0 = _start; ... one walker <libc_start_init>

create-fself turns the section into `PT_SCE_PROCPARAM` (0x61000001, 0x50 bytes) at the start of the
RW `PT_LOAD`, and the process parameter's three pointers are `R_X86_64_RELATIVE` relocations.

A first version pointed the libc parameter's heap fields at weak references to `sceLibcHeapSize` and
`sceLibcHeapExtendedAlloc`. lld turned the undefined weak reference into an import, and create-fself
refused: `missing library for symbol (sceLibcHeapSize)`. The default is now null there; see below.

## First console run, and three follow-ups

`g1smoke-ORBS00007-orb36-crt-1451` (default crt) booted, and every line matched earlier runs:
`ctor runs 1`, `init_prio` at 1 and 2, module `ctors 11 … 11 … dtor ran 1`, `procparam found size 0x50
magic ORBI sdk 0x1000051`, `libc param present`, 439 MiB flexible memory free at main.

1. **sdk 0x1000051 is right.** create-fself rewrites the SDK version field of the process
   parameters (its `-sdkver`, default 16777297 = 0x01000051; `RewriteSDKVersion` in its binary). The
   `.oelf` of both the new build and the transitional-crt baseline holds `51 00 00 01` at +0x10,
   while both ELFs hold 0x04508101. The smoke test reads the right block. crt1.c now carries
   0x01000051, so the ELF says what the console sees.
2. **argv[0] "" and progname "".** The loader passed argc 1 and a non-null argv[0] pointing at an empty
   string (a wrong layout would have given a wild pointer, not a valid empty string). Nothing static
   in the old binary says what the loader passes, so the old run cannot be compared from the host;
   the smoke test now prints the raw block (`crt.entry`: `ap[0..4]` and the string at `ap[1]`) through
   a hidden `__orbsdk_entry_ap` to settle it on the next run. Until then: empty is what this loader
   passed to this crt.
3. **The exit report.** The exit path itself is unchanged: `exit` → `__funcs_on_exit` →
   `libc_exit_fini` → `__stdio_exit` → `_Exit` → libkernel's `_exit` → SIGSYS. What changed is `%rbp`.
   Every earlier exit report shows `rbp: 0`; the kernel then has no frame chain to walk, prints an
   empty `# backtrace:` and the `# dynamic libraries:` list. The first crt1 was compiled with a frame
   pointer, so `__orbsdk_start` pushed `%rbp` and left it pointing at its frame, and none of libc's
   exit functions touch `%rbp`. With `%rbp` non-zero the kernel walks the user stack while holding a
   lock and logs `copyin: eboot.bin has nonsleeping lock` (the same line appears in
   `g1-smoke-how-2026-09-21.klog`, the one earlier report with non-zero rbp). crt1.c is now built with
   `-fomit-frame-pointer`; `__orbsdk_start` no longer touches `%rbp` (checked in the disassembly), so
   `%rbp` is 0 from `_start` to the SIGSYS as before. The unregistered `cleanup` does not explain the
   difference: it would only add a call before the atexit handlers. Whether to register it is
   measurable with the new knob `ORBSDK_CRT_ATEXIT_CLEANUP` (`--crt-define`), not deployed yet.

## Console probes (AC4): results

Four variants of the smoke test, built with the first crt (heap fields null, replace tables present),
run by the user on 2026-09-22:

| package | build | result |
|---|---|---|
| `orb36-nolibcparam` | no `_sceLibcParam` (process parameter's pointer null) | **dies before main**: `exception: 0xa0020103 (PRX_RUNTIME_ERROR)`, rip in libkernel, libSceLibcInternal loaded |
| `orb36-noreplace` | libc parameter without the malloc/new/TLS replace tables | boots, every line passes, `malloc replace null`, 439 MiB free at main |
| `orb36-heapparam` | heap fields pointing at local `SIZE_MAX` and 1 | boots, every line passes, 439 MiB |
| `orb36-bigheap` | `-u sceLibcHeapSize -u sceLibcHeapExtendedAlloc` (liborbis) | boots, every line passes, 439 MiB |

Conclusions:

- `_sceLibcParam` is required: libSceLibcInternal is loaded into every process and fails without it.
- The replace tables are not needed. The default crt no longer carries them (slots 0x30, 0x38, 0x60
  are null).
- The flexible memory free at `main` is 439 MiB in every variant, so it does not show whether a
  program's heap request reaches Sony's libc. The consumer that needs it is deqp-vk (ORB-42.4).

### The heap opt-in under this crt

The transitional crt pointed the heap fields at local copies holding `SIZE_MAX` and 1, and doc-12
records that deqp-vk still needed the exported `sceLibcHeapSize`/`sceLibcHeapExtendedAlloc` from
liborbis. Which of the two Sony's libc reads is not known, so the default crt now gives it both
when, and only when, the program opts in: `orbis_bigheap.c` defines hidden aliases
`__orbsdk_libc_heap_size` and `__orbsdk_libc_heap_extended` of the two exported objects, and crt1
points the heap fields at them through weak hidden references. Hidden, because a hidden undefined
weak symbol resolves to 0 at link time and makes no import (the default-visibility weak reference of
the first attempt became an import and create-fself refused it); an alias, because a hidden
reference to the exported name itself would make the name hidden. Measured on the smoke test:

- without the opt-in: both references stay undefined, the heap fields are 0, no relocation.
- with `--bigheap`: `R_X86_64_RELATIVE` at `_sceLibcParam+0x10` and `+0x20` to the addresses of
  `sceLibcHeapSize` and `sceLibcHeapExtendedAlloc`, which stay `GLOBAL DEFAULT` in `.symtab`.

deqp-vk, which links the opt-in, is the console check: 67/69 on the smoke case list as before, and no
`ResourceError` at start.

## Clean room: what the writer was given and forbidden

Given: the task's fact sheet (entry, section names, loader behaviour for modules, the link order),
FreeBSD `lib/csu`, musl's source, libc.a's non-crt members, the project's docs 3, 9, 10, 12, 16,
`orbis.ld`, the SDK headers and import stubs, consumers (`tests/g1-smoke`, `orbis_bigheap.c`,
RetroArch's `dylib.c`), and readelf/hexdump of working binaries (layout, symbols, data; not crt code).

Forbidden: `runtime/libc-fixes/crt/`, `crt_abi.sh` and the crt part of `tests/libc-fixes/check.sh`
(and their history); objects built from them; the OpenOrbis SDK's crt objects and sources;
`../orbis-compat/crt` and anything in `orbis-compat` or `orbis-porting-kit` about the crt; doc-15,
`docs/review-2026-09-20.md`, `docs/survey-2026-09-20.md`; disassembly of `_start`, `_init`, `_fini` or
any crt code in a linked binary.

Exposure to note: one `grep -rn` over the worktree, run to find remaining references to the old crt
after the new one was written and wired in, printed about fifteen matching lines of the forbidden
`runtime/libc-fixes/crt/*` and `crt_abi.sh` (comments: that the old crt needed neither crti.o nor
crtn.o and relied on musl's weak `_init`, that one call was a tail call, the bytes of the SDK's
crti/crtn `.init`/`.fini`). The design was complete and built by then and nothing was changed because
of it. The baseline symbol table (allowed) also showed the old crt's symbol names (`_start_ps4_c`,
`module_start`, `module_stop`, the local `sceLibcHeapSize` copies); doc-12 states that the old crt1's
heap copies are local.

## Final console run (orb36-crt3, 2026-09-22)

- deqp-vk smoke list: 67/69 passed, 2 NotSupported, no ResourceError at start. The heap opt-in reaches
  Sony's libc through the libc parameter's heap fields under this crt.
- g1smoke: every line as before; `crt.libc ... malloc replace null`; the exit report shows `rbp: 0`, an
  empty backtrace and the library list, with no `copyin` line.
- `crt.entry ap 0x7eeffadd0: 1 0x7eeffaf70 0 0 3; ap[1] -> ""`: the loader passes argc 1, one argv
  entry pointing at an empty string, the argv terminator, an empty environment, then an aux vector.
  An empty program name is the platform's answer.
- hello, triangle and OpenGothic run.

## Left open

- Registering the loader's `cleanup` (`%rsi` at `_start`) with `atexit`, and the SIGSYS at exit, are
  ORB-18's. `ORBSDK_CRT_ATEXIT_CLEANUP` builds the variant; it has not run.


## The executable's static TLS block (ORB-57)

The loader places it at the thread pointer minus the TLS segment's size **rounded up to 32 bytes**. lld's local-exec code rounds to PT_TLS's own `p_align`, so `sysroot/ldscripts/orbis.ld` aligns `.tdata` to 32 and the two agree. `abi/orbis_abi.h` records the measurement (`ORBIS_ABI_TLS_OFFSET_ALIGN`).

Measured 2026-09-22 at PT_TLS size 0x98: the loader's block, read from the first module's entry in the DTV at `%fs:8`, sat at `tp-0xa0` = round(0x98, 32). That size was chosen because round(0x98, 16) + 16 gives a different answer, 0xb0, and this rules it out.

With `p_align` 8 the first program on the FreeBSD libc read jemalloc's thread state 24 bytes off its true position and crashed in `pthread_mutex_lock` with an arena pointer of 2. Every earlier orbsdk executable had TLS too (OpenGothic 0x2168, RetroArch 0x22f0, both `p_align` 16), so each read its thread-locals at the wrong offset without anything visibly failing — worth re-checking as those ports are rebuilt (ORB-58).

`tests/libc/hello` compares the loader's block with lld's assumption before anything allocates, and stops with a message if they differ.

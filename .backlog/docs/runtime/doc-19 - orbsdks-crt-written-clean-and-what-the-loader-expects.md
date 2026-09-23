---
id: doc-19
title: 'orbsdk''s crt: written clean, and what the loader expects'
type: specification
created_date: '2026-09-22 13:30'
updated_date: '2026-09-23 10:08'
---
ORB-36, ORB-57. Written under the clean-room rule (CLAUDE.md) by a fresh agent; what it was given and
forbidden is at the end.

## What was built

| file | what |
|---|---|
| `runtime/crt/start.S` | `_start`, the executable's `e_entry`: clears `%rbp`, aligns the stack to 16, calls `__orbsdk_start(ap, cleanup)` |
| `runtime/crt/crt1.c` | the process parameters (`.data.sce_process_param`, the libc, memory and filesystem parameters), `__dso_handle = 0`, and `__orbsdk_start` |
| `runtime/crt/crtlib.c` | the module parameters (`.data.sce_module_param`), `__dso_handle = &__dso_handle`, `_init` (DT_INIT), `_fini` (DT_FINI) and the exported `__orbsdk_module_init` |
| `runtime/crt/build.sh` | compiles `crt1.o` (start.S + crt1.c, `ld.lld -r`) and `crtlib.o` with the pinned clang, freestanding; extra `-D` knobs build probe variants |
| `runtime/crt/check-elf.sh` | host check of a linked image against the contract below |

`scripts/build-runtimes.sh` calls `runtime/crt/build.sh` into `build/prefix/lib/crt`, and
`scripts/build-sysroot.sh` copies `crt1.o` and `crtlib.o` into `<sysroot>/usr/lib`. All four source files
are BSD-2-Clause.

There is no `crti.o`/`crtn.o`: nothing on the link line names them, the linker script's `.init`/`.fini`
are empty, and the start path never calls `_init` in an executable at all.

## The contract

**Executable.** The loader enters at `_start` with `%rdi = ap` (`*(int *)ap` is argc, `ap + 1` is argv)
and `%rsi = cleanup`, the convention of FreeBSD's amd64 `_start`. `__orbsdk_start` then does what
FreeBSD's static `crt1` does, inline: `environ` and `__progname` if the loader left them null,
`atexit(run_fini_array)` so `.fini_array` runs after every atexit handler, then `.preinit_array` and
`.init_array` forward, then `exit(main(argc, argv, environ))`. **The crt walks `.init_array` itself**,
because the loader does not.

`cleanup` is not registered with `atexit` (FreeBSD does register it for dynamic programs); the knob
`ORBSDK_CRT_ATEXIT_CLEANUP` builds the variant that does, and it has not been run.

Switching to FreeBSD's own `__libc_start1(argc, argv, env, cleanup, main)`, which an earlier version of
this document left open "for ORB-18", is not taken and needs no task: `__orbsdk_start` does the same four
things inline, and there is nothing to call. Measured 2026-09-23 —
`llvm-nm --defined-only build/sysroot/usr/lib/libc.a` matches no `libc_start` symbol at all, because the
start path belongs to `lib/csu`, which orbsdk replaced rather than built (doc-20's left-out list).

**Module.** The loader applies relocations, calls `DT_INIT` = `_init` at load and `DT_FINI` = `_fini` at
`sceKernelStopUnloadModule`, never calls `module_start` and does not walk `.init_array` (facts given,
measured earlier by the project; doc-15 has the table). `_init` and `__orbsdk_module_init` both call one
`run_constructors`, which walks `.init_array` forward behind an atomic flag, so constructors run at most
once whichever is called first or however often. `_fini` runs only if constructors ran, and only once:
the module's own weak `__cxa_finalize(0)` — present only if something registered a handler, e.g. a C++
static's destructor — and then `.fini_array` in reverse, the order FreeBSD's `crtbegin.c` uses for a
shared object. That atexit part is new behaviour: **a module's C++ static destructors now run at unload.**
The module's `e_entry` is 0, as in working modules, and the `cannot find entry symbol _start` warning at
module link stays. `__orbsdk_module_init` is `int32_t (void)`, returns 0, default visibility.

`orbis-elf` builds a module's export library from `.symtab`'s globals, which is the half of the symbol
question this crt depends on and is unchanged since ORB-62 made a module a shared object. What a module's
`.dynsym` holds now is doc-15's subject.

## The executable's static TLS block (ORB-57)

⚠ The loader places it at the thread pointer minus the TLS segment's size **rounded up to 32 bytes**.
lld's local-exec code rounds to PT_TLS's own `p_align`, so `sysroot/ldscripts/orbis.ld` aligns `.tdata`
to 32 and the two agree. `abi/orbis_abi.h` records the measurement (`ORBIS_ABI_TLS_OFFSET_ALIGN`).

Measured 2026-09-22 at PT_TLS size 0x98: the loader's block, read from the first module's entry in the DTV
at `%fs:8`, sat at `tp-0xa0` = round(0x98, 32). That size was chosen because round(0x98, 16) + 16 gives a
different answer, 0xb0, and this rules it out.

With `p_align` 8 the first program on the FreeBSD libc read jemalloc's thread state 24 bytes off its true
position and crashed in `pthread_mutex_lock` with an arena pointer of 2. Every earlier orbsdk executable
had TLS too (OpenGothic 0x2168, RetroArch 0x22f0, both `p_align` 16), so each read its thread-locals at the
wrong offset without anything visibly failing — worth re-checking as those ports are rebuilt (ORB-58).

`tests/libc/hello` compares the loader's block with lld's assumption before anything allocates, and stops
with a message if they differ.

## The heap opt-in under this crt

The transitional crt pointed the libc parameter's heap fields at local copies holding `SIZE_MAX` and 1,
and deqp-vk still needed the exported `sceLibcHeapSize`/`sceLibcHeapExtendedAlloc` from liborbis
(doc-12). Which of the two Sony's libc reads is not known, so the default crt gives it both when, and only
when, the program opts in: `orbis_bigheap.c` defines hidden aliases `__orbsdk_libc_heap_size` and
`__orbsdk_libc_heap_extended` of the two exported objects, and crt1 points the heap fields at them through
weak hidden references.

⚠ **Hidden, because a hidden undefined weak symbol resolves to 0 at link time and makes no import.** The
first attempt used a default-visibility weak reference, lld turned it into an import, and the post-link
step refused: `missing library for symbol (sceLibcHeapSize)`. An alias rather than a direct reference,
because a hidden reference to the exported name itself would make the name hidden — and a hidden
definition is not found by Sony's load-time lookup either (doc-12).

Measured on the smoke test:

- without the opt-in: both references stay undefined, the heap fields are 0, no relocation.
- with `--bigheap`: `R_X86_64_RELATIVE` at `_sceLibcParam+0x10` and `+0x20` to the addresses of
  `sceLibcHeapSize` and `sceLibcHeapExtendedAlloc`, which stay `GLOBAL DEFAULT` in `.symtab`.

deqp-vk, which links the opt-in, is the console check: 67/69 on the smoke case list as before, and no
`ResourceError` at start.

## Measurements (host)

Baseline: the smoke test built in this worktree with the transitional crt, before any change. The
parameter blocks:

- `.data.sce_process_param`, 0x50 bytes, page-aligned, first in the RW segment:
  `size 0x50 · "ORBI" · 3 · sdk 0x04508101 (in the ELF; see below) · 4 × null · libc → _sceLibcParam · mem → _sceKernelMemParam · fs → _sceKernelFsParam`.
- `_sceLibcParam`, 0x90 bytes in `.data.rel.ro`: `size 0x90 · u32 12 · u32 1`; pointers at 0x10 (a local
  `sceLibcHeapSize` = `SIZE_MAX`), 0x20 (a local `sceLibcHeapExtendedAlloc` = 1), 0x30 (malloc replace
  table), 0x38 (new replace table), 0x60 (malloc replace for TLS); every other slot null.
- Replace tables (no longer carried, see the probes below): `size 0x70 · 1` (malloc), `size 0x70 · 2`
  (new), `size 0x38 · 1` (TLS), function slots all null. `_sceKernelMemParam`: `size 0x30`, rest null.
  `_sceKernelFsParam`: `size 0x10`, rest null.
- Module: `.data.sce_module_param`, 0x18 bytes: `size 0x18 · 0x3c13f4bf · 1 · 0x01000051`.
- `PT_INTERP` `/libexec/ld-elf.so.1` comes from the clang driver's `-dynamic-linker`, which survives
  `-nostdlib` (doc-3); a crt that also carried `.interp` would double the string, so this one does not. A
  module has no `PT_INTERP` at all since ORB-62 (doc-15).
- The baseline libc was musl: its `__init_libc` does not call `__init_tls`, and the baseline links the weak
  no-op `__init_ssp` (`__stack_chk_fail.lo` is not extracted), so nothing wrote `%fs:0x28` at start.

`runtime/crt/check-elf.sh`, re-run 2026-09-23:

    ok  g1smoke.elf: e_entry 0x107580 = _start; .data.sce_process_param at 0x184000, 0x50 bytes, ORBI
    ok  g1smoke.elf: .init_array at 0x179e88, one walker <__orbsdk_start>
    ok  g1mod.elf: .data.sce_module_param at 0xe8000, 0x18 bytes; DT_INIT = _init, DT_FINI = _fini; __orbsdk_module_init exported
    ok  g1mod.elf: .init_array at 0xddec8, one walker <run_constructors>

⚠ The walker named in the ORB-36 run of this check was `<libc_start_init>`, musl's; since ORB-57 the crt
walks `.init_array` itself and the name is `<__orbsdk_start>`. The ORB-36 run covered `hello`, `triangle`
and `Gothic2Notr.elf` as well, all ok.

The post-link step turns `.data.sce_process_param` into `PT_SCE_PROCPARAM` (0x61000001, 0x50 bytes) at the
start of the RW `PT_LOAD`, and the process parameter's three pointers are `R_X86_64_RELATIVE` relocations.

⚠ **Everything measured in September 2026 above and below was measured against `create-fself`, and the
tool is gone.** ORB-26 replaced it with `tools/orbis-elf.py`, which reproduces its output byte for byte on
any input it is handed (doc-22), so every measured *value* holds and only the tool's name is stale — with
one exception, `DT_SCE_ORIGINAL_FILENAME`, which `orbis-elf` deliberately writes differently (doc-17).

## On the console

**First run, `g1smoke-ORBS00007-orb36-crt-1451`** (default crt): booted, and every line matched earlier
runs — `ctor runs 1`, `init_prio` at 1 and 2, module `ctors 11 … 11 … dtor ran 1`, `procparam found size
0x50 magic ORBI sdk 0x1000051`, `libc param present`, 439 MiB flexible memory free at main. Two facts it
settled and one trap it found:

1. **sdk 0x1000051 is right.** create-fself rewrites the SDK version field of the process parameters (its
   `-sdkver`, default 16777297 = 0x01000051; `RewriteSDKVersion` in its binary). The `.oelf` of both the
   new build and the transitional-crt baseline holds `51 00 00 01` at +0x10, while both ELFs hold
   0x04508101. The smoke test reads the right block. crt1.c now carries 0x01000051, so the ELF says what
   the console sees.
2. **The loader passes argc 1, one argv entry pointing at an empty string, and an empty environment.**
   Read from the raw block on the final run: `crt.entry ap 0x7eeffadd0: 1 0x7eeffaf70 0 0 3; ap[1] -> ""`
   — argv[0], the argv terminator, an empty environment, then an aux vector. **An empty program name is
   the platform's answer**, not a wrong layout: that would have given a wild pointer, not a valid empty
   string.
3. ⚠ **The exit report, and `%rbp`.** The exit path itself is unchanged: `exit` → the libc's atexit list →
   `__stdio_exit` → `_Exit` → libkernel's `_exit` → SIGSYS. What changed was `%rbp`. Every earlier exit
   report shows `rbp: 0`; the kernel then has no frame chain to walk, prints an empty `# backtrace:` and
   the `# dynamic libraries:` list. The first crt1 was compiled with a frame pointer, so `__orbsdk_start`
   pushed `%rbp` and left it pointing at its frame, and none of the libc's exit functions touch `%rbp`.
   With `%rbp` non-zero the kernel walks the user stack while holding a lock and logs
   `copyin: eboot.bin has nonsleeping lock` (the same line appears in `g1-smoke-how-2026-09-21.klog`, the
   one earlier report with non-zero rbp). crt1.c is now built with `-fomit-frame-pointer` and
   `__orbsdk_start` no longer touches `%rbp` (checked in the disassembly), so `%rbp` is 0 from `_start` to
   the SIGSYS as before. The unregistered `cleanup` does not explain the difference: it would only add a
   call before the atexit handlers.

**The four probes (AC4)**, variants of the smoke test built with the first crt (heap fields null, replace
tables present), run by the user on 2026-09-22:

| package | build | result |
|---|---|---|
| `orb36-nolibcparam` | no `_sceLibcParam` (process parameter's pointer null) | **dies before main**: `exception: 0xa0020103 (PRX_RUNTIME_ERROR)`, rip in libkernel, libSceLibcInternal loaded |
| `orb36-noreplace` | libc parameter without the malloc/new/TLS replace tables | boots, every line passes, `malloc replace null`, 439 MiB free at main |
| `orb36-heapparam` | heap fields pointing at local `SIZE_MAX` and 1 | boots, every line passes, 439 MiB |
| `orb36-bigheap` | `-u sceLibcHeapSize -u sceLibcHeapExtendedAlloc` (liborbis) | boots, every line passes, 439 MiB |

- ⚠ **`_sceLibcParam` is required**: libSceLibcInternal is loaded into every process and fails without it.
- The replace tables are not needed. The default crt no longer carries them (slots 0x30, 0x38, 0x60 are
  null).
- The flexible memory free at `main` is 439 MiB in every variant, so it does not show whether a program's
  heap request reaches Sony's libc. The consumer that needs it is deqp-vk (ORB-42.4).

**Final run (orb36-crt3, 2026-09-22).** deqp-vk smoke list: 67/69 passed, 2 NotSupported, no
`ResourceError` at start — the heap opt-in reaches Sony's libc through the libc parameter's heap fields
under this crt. g1smoke: every line as before, `crt.libc ... malloc replace null`, and the exit report
shows `rbp: 0`, an empty backtrace and the library list with no `copyin` line. hello, triangle and
OpenGothic run.

## Left open

Registering the loader's `cleanup` (`%rsi` at `_start`) with `atexit`, and the SIGSYS at exit.
`ORBSDK_CRT_ATEXIT_CLEANUP` builds the variant; it has not run. ⚠ **This was assigned to ORB-18, which is
Done** — the FreeBSD libc landed without touching either question, so both are still open and belong to
whoever next has a console run to spare. The SIGSYS is this console's normal exit (doc-4), so it is a
curiosity rather than a defect.

## What each part is based on

| part | basis |
|---|---|
| `_start` | FreeBSD `lib/csu/amd64/crt1_s.S` (BSD-2-Clause, fetched from freebsd-src main): the `(ap, cleanup)` convention, argc as a 32-bit read, `.cfi_undefined %rip`. The stack alignment is the SysV ABI's. |
| handover to libc | musl v1.1.24 `src/env/__libc_start_main.c` (MIT, local clone) and the disassembly of the SDK libc.a's own `__libc_start_main.lo`, `exit.lo`, `atexit.lo`, `__stack_chk_fail.lo` (members other than crt). This was the basis at writing time; ORB-57 replaced the handover with the FreeBSD shape above. |
| `__dso_handle` | FreeBSD `lib/csu/common/crtbegin.c`: 0 in an executable, its own address in a shared object. |
| module `_init`/`_fini` order | FreeBSD `crtbegin.c` (SHARED: `__cxa_finalize` then dtors) and musl `src/exit/exit.c` (atexit, then `.fini_array` reverse). |
| process / libc / mem / fs parameter layout and values | measured: hexdump and relocations of `.data.sce_process_param` and `.data.rel.ro` in the smoke test built with the transitional crt, plus that build's symbol table for the names (`_sceLibcParam`, `_sceKernelMemParam`, `_sceKernelFsParam`, `sceLibcMallocReplace`, `sceLibcNewReplace`, `sceLibcMallocReplaceForTls`, `sceLibcHeapSize`, `sceLibcHeapExtendedAlloc`). Public documentation (psdevwiki) was not reachable (HTTP 403), so fields without a measured meaning are named `unknown_*`. |
| module parameter | measured: hexdump of `.data.sce_module_param` in the smoke test's module. |
| section placement | `sysroot/ldscripts/orbis.ld` and doc-9; the libc/mem/fs parameters and replace tables are put in `.data.rel.ro`, where the working executable had them. |

## What this document said before

⚠ **Until 2026-09-23 the contract above described the musl handover, and contradicted this document's own
"What was built" table.** It said `__orbsdk_start` copies argv into a frame laid out as musl expects —
argv, NULL, an empty environment, then an aux vector with `AT_PAGESZ = 0x4000` — and calls
`__libc_start_main(main, argc, vec, 0, 0, 0)` in the SDK's `libc.a`, which ran `__init_libc` and
`__libc_start_init` and never returned. That was true of the first crt, against musl. ORB-57 replaced it
with the FreeBSD shape and the paragraph was not swept; `grep -n __libc_start_main runtime/crt/*.c` finds
nothing today. The argv copy and the synthetic aux vector are gone with it, so the `AT_PAGESZ` the crt used
to fabricate is nowhere in the start path — the page size is `abi/orbis_abi.h`'s measured constant
(ORB-31). The same paragraph named musl's atexit list `__funcs_on_exit` for the module side; ORB-57 moved
that to the C library's `__cxa_finalize`, which is what `crtlib.c` calls today, with the order and the
once-only guard unchanged.

⚠ **It also said a module's exports come from `.symtab` globals and that `.dynsym` lists none of the
program's functions. The second half stopped being true in ORB-62.** It was an accurate reading of a
`-pie` module: lld put nothing of a program's own in an executable's `.dynsym`, and `sceKernelDlsym`
worked anyway because the post-link step published the export library from `.symtab`. A module is
`-shared -Bsymbolic` now, and `llvm-readelf --dyn-syms tests/g1-smoke/build/g1mod.elf` gives 1445 defined
dynamic symbols (doc-15).

## Clean room: what the writer was given and forbidden

**Given:** the task's fact sheet (entry, section names, loader behaviour for modules, the link order),
FreeBSD `lib/csu`, musl's source, the SDK libc.a's non-crt members, the project's docs 3, 9, 10, 12, 16,
`orbis.ld`, the SDK headers and import stubs, consumers (`tests/g1-smoke`, `orbis_bigheap.c`, RetroArch's
`dylib.c`), and readelf/hexdump of working binaries (layout, symbols, data; not crt code).

**Forbidden:** `runtime/libc-fixes/crt/`, `crt_abi.sh` and the crt part of `tests/libc-fixes/check.sh`
(and their history); objects built from them; the OpenOrbis SDK's crt objects and sources;
`../orbis-compat/crt` and anything in `orbis-compat` or `orbis-porting-kit` about the crt; doc-15,
`docs/review-2026-09-20.md`, `docs/survey-2026-09-20.md`; disassembly of `_start`, `_init`, `_fini` or any
crt code in a linked binary. The transitional crt (`runtime/libc-fixes/crt`) and
`runtime/libc-fixes/test/crt_abi.sh` were removed with `git rm` without being opened.

**Exposure to note:** one `grep -rn` over the worktree, run to find remaining references to the old crt
after the new one was written and wired in, printed about fifteen matching lines of the forbidden
`runtime/libc-fixes/crt/*` and `crt_abi.sh` (comments: that the old crt needed neither crti.o nor crtn.o
and relied on musl's weak `_init`, that one call was a tail call, the bytes of the SDK's crti/crtn
`.init`/`.fini`). The design was complete and built by then and nothing was changed because of it. The
baseline symbol table (allowed) also showed the old crt's symbol names (`_start_ps4_c`, `module_start`,
`module_stop`, the local `sceLibcHeapSize` copies).

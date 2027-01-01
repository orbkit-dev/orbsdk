---
id: decision-24
title: 'A loadable module is a shared object, not a PIE'
date: '2026-09-23 07:23'
status: accepted
---
## Context

Every `.prx` orbsdk built was linked as a **position-independent executable**, not as a shared
object, and nobody had noticed because the image still loaded and still ran.

`toolchain/orbis-clang` takes `-shared` as the flag that **selects** `orbis-module.cfg` and removes it
from the argv; `orbis-common.cfg`, which both configs include, supplied `-pie`. So `-shared` never
reached lld. lld therefore linked a module as the program, and did what a linker should do for a
program: resolved every thread-local access to **local-exec**, with the offset from the thread pointer
baked into the instruction.

The consequence is ORB-62. A loaded module's thread-locals landed inside the **executable's** static
TLS block at offsets the module's own link had chosen. Measured across 114 core images and the RetroArch
frontend: the frontend's block is 0x2370 bytes and a core's is 152 in 101 of 105 built cores. The five
libc and libc++abi objects at the tail happen to coincide between the two, which is why modules looked
fine for months; the one that could not is jemalloc's `__je_tsd_tls`, which a core wrote at
TP-0x98…TP-0x30 — inside the frontend's `debug_dump_flags` cache from Mesa's `u_debug.c`, 95.9% of that
0x2370 and linked twice because Mesa's `src/util` is vendored separately into `libEGL.a`, `libgallium`
and `libvulkan_radeon.a`. Two allocators writing two different 104-byte regions.

**Rejected: a TLS model.** The task expected the repair to be `-ftls-model=global-dynamic` on modules
and on every archive they link, which means a second set of `libc`, `libm`, `libstdthreads`, `libc++`,
`libc++abi`, `liborbis` and `liborbsdk-overrides` — or the whole SDK compiled that way at the cost of a call
per thread-local access in every executable. Neither is needed: the archives already carried relocatable
TLS and it was the link that threw it away.

## Decision

**An executable is linked `-pie`. A loadable module is linked `-shared -Bsymbolic -Wl,--no-undefined`.
No `-ftls-model` anywhere, and no second set of archives.**

Measured on one module:

| | `-pie` (before) | `-shared` | `-shared -Bsymbolic` (now) |
|---|---|---|---|
| `%fs:` accesses | 153 | 11 | 11 |
| `__tls_get_addr` calls | 0 | 143 | 143 |
| `R_X86_64_DTPMOD64` | 0 | 5 | 5 |
| `R_X86_64_TPOFF64` (0 since 2026-12-31) | 0 | 2 | 2 |
| `R_X86_64_JUMP_SLOT` | 90 | 615 | 91 |
| `R_X86_64_GLOB_DAT` | 3 | 146 | 3 |

The instruction after the thread-pointer read is the whole story: a `leaq` with `-0x38` baked in
becomes a register-indexed `movl`, the offset written by the loader. The symbols that gain
loader-filled relocations are exactly the four ORB-62 named — `_ThreadRuneLocale`, `__thread_locale`,
`__je_tsd_tls`, `__je_tsd_initialized` — and the `.prx` imports `__tls_get_addr` from libkernel, NID
`vNe1w4diLCs`.

**`-Bsymbolic` is not a size optimisation.** A plain `-shared` link also makes every symbol
preemptible: on the 2048 core, 806 of the 906 names reached through a `JUMP_SLOT` or `GLOB_DAT` are
symbols the module **defines itself** — `malloc`, `free`, `calloc`, `memcpy`, `__cxa_throw`,
`__cxa_guard_*`, the whole `__je_*` set — handed to the loader's resolution order to pick a module for.
Which one it would pick is unmeasured and does not need measuring: a core is not asking to be interposed.
`-Bsymbolic` binds them locally again and keeps the entire TLS result, resolving the module-local
`DTPOFF64` at link time, which is correct because an offset inside the module's own block is known
statically. What must remain the loader's is **which** block, and that is `DTPMOD64`.

**`--no-undefined` replaces a gate this decision removed.** A shared object may carry undefined symbols,
so lld stopped refusing a module whose own symbols were missing, where the `-pie` link had refused it.
Of 138 cores a raw sweep then called OK, 14 could not resolve their own symbols — flycast was reported OK
at 25 MiB with 48 of its own naomi and network symbols missing. The flag costs nothing real because it
exempts *weak* undefined symbols, which is what `g1mod`'s `module_start`/`module_stop` pair relies on
(ORB-71; the surviving cases are ORB-69).

## Consequences

**No initial-exec variable in a module, since 2026-12-31.** jemalloc pinned its two to initial-exec, so a module had two
`TPOFF64` relocations beside its `DTPMOD64`. The loader does fill them, with an offset outside the thread's block. Measured
on the PlayStation 4 with a program that loads a module and then starts 240 threads:

| the program's block | offset of `__je_tsd_tls` | with initial-exec | through `__tls_get_addr` |
|---|---|---|---|
| 0xa0 | -0x6a0 | the thread library crashes | 240 of 240 |
| 0x2310 | not read | 240 of 240 | 240 of 240 |
| 0x24a0 | -0x2aa0 | the thread library crashes | 240 of 240 |
| 0x3fa0 | not read | not read | 240 of 240 |

Both offsets give 0x880dabfc0 in the main thread, 0x40 below the first segment of libkernel's heap (0x880dac000). The
size of the program's block decides what is there, so RetroArch, with 0x2368, ran for months. `runtime/libc/patches/0008`
removes the model from jemalloc, and `orbis-elf` refuses a module that has a `TPOFF64`. A module built before that has the
defect until it is built again.

**Verified on the console, 2026-09-23, package `g1smoke-ORBS00007-modtls-0918-20260923.pkg`:**

```
module.tls  before-load thread 7/7, loading thread 7/7, after-load thread 7/7; unload rc 0x0
```

Two things only hardware could answer, and now has:

- **libkernel's `__tls_get_addr` grows the DTV of a thread that already existed.** A DTV is per thread
  and built when the thread starts, so a module loaded by `sceKernelLoadStartModule` into a process
  whose threads are already running has no slot in them. That is exactly RetroArch's case and it was
  the open risk. The probe starts a thread, waits, loads the module, and only then has that thread
  touch the module's thread-locals.
- **It does not recurse into malloc.** jemalloc pinned its `tsd` to initial-exec on purpose
  (`JEMALLOC_TLS_MODEL`; not since 2026-12-31) because `__tls_get_addr` typically allocates, and in a `-shared` core `malloc`
  calls `__tls_get_addr` on every invocation — 203 call sites across 128 functions, 55 of them in 15
  allocator entry points. The hazard was unmeasurable from bytes here: the sysroot holds only the NID
  stub, one `movabs` and a `ret`, and no decrypted `libkernel.sprx` exists in this tree. Bit 2 of the
  probe is a 64-byte `malloc`, written and read back, and it is set in all three threads.

- **Every `.prx` changes shape**, so this is not a flag with a local effect. A module has no
  `PT_INTERP` — a shared object has no interpreter to name, lld writes no `.interp` for `-shared` and
  has no flag to ask for one — and it carries `DTPMOD64`/`TPOFF64` relocations against a TLS symbol
  whose `st_value` is legitimately 0. `orbis-elf` was changed for both. `create-fself` accepts neither,
  which is why ORB-26 had to land first, and RetroArch's `Makefile.orbis`, `ps4/build-core.sh` and
  `ps4/build-cores.sh` all moved to `orbis-elf` with this change.
- **`tests/orbis-elf/check.sh` builds the old link as a control.** The `-pie` module must have no TLS
  relocation and never call `__tls_get_addr`; the `-shared` one must have both; every surviving `%fs:`
  must be a bare `%fs:0x0` rather than a baked-in offset; and `JUMP_SLOT`/`GLOB_DAT` must stay near
  the control's, which is what catches `-Bsymbolic` silently going away. An assertion that cannot fail
  is not one.
- **The byte comparison against `create-fself` ran on the `-pie` control** until 2027-01-01 (decision-7), which was the honest
  like-for-like: what changed is the link, not the tool, and `orbis-elf` still reproduces the
  predecessor byte for byte on any input it is handed.
- **What this did not fix, and what that turned out to be**: a core still took a SIGBUS before its first
  `retro_run`. The core loaded, which it could not before, and no TLS corruption appeared anywhere in
  that run — so it was a different defect, and ORB-63 found it: the jemalloc page hook reported a
  successful *decommit*, so `calloc` stopped zeroing ([[decision-19]]). A libretro core runs now.
- **What would reverse this**: a loader that refused a module with no `PT_INTERP`, or a
  `__tls_get_addr` that could not serve a pre-existing thread. Both were the risks and both were
  measured away in one console run.

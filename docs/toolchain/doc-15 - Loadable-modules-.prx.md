---
id: doc-15
title: Loadable modules (.prx)
type: specification
created_date: '2026-09-21 19:16'
updated_date: '2026-12-31 15:20'
---
ORB-42.3.1. How orbsdk links a loadable module and what the console's loader does with one. Measured on
the console on 2026-09-21 (abi/measure/g1-smoke-module-*.klog); the link changed in ORB-62 and ORB-71.

## The link: a module is a shared object

Three differences from an executable's link, and nothing else: `-shared -Bsymbolic -Wl,--no-undefined`
instead of `-pie`, and `crtlib.o` instead of `crt1.o`. The overrides in `liborbsdk-overrides.a` are forced by
name with `-Wl,-u,<name>` exactly as an executable's are (decision-20), and the archive is ahead of
`-lc` in both links. The driver has the whole line: `-shared` selects `orbis-module.cfg` (doc-16).

```
orbis-clang++ -shared <objects> -o mod.elf
orbis-elf build mod.elf --oelf mod.oelf --prx mod.prx --paid 0x3800000000000011
```

`orbis-elf` replaced `create-fself` in ORB-26, and the
`-shared` change is why it had to: `create-fself` requires a `PT_INTERP` and drops a symbol whose
`st_value` is 0, and a shared object has neither (decision-24).

**`-Bsymbolic` is not an optimisation.** Without it every name the module defines itself — `malloc`,
`free`, `__cxa_throw`, the whole `__je_*` set — becomes preemptible and is handed to the loader to pick
a module for. It also resolves the module-local `DTPOFF64` at link time, which is right, because an
offset inside the module's own TLS block is known statically; what must stay the loader's is **which**
block, and that is `DTPMOD64`.

**⚠ `-Wl,--no-undefined` looks wrong on a shared object and is not (ORB-71).** A shared object may
carry undefined symbols, so the moment ORB-62 stopped linking a `.prx` as a PIE, lld stopped refusing a
module that cannot resolve its own symbols — and nothing replaced that check. ORB-60 measured the cost
on 2026-09-23: of 138 libretro cores a sweep reported OK, **14 could not resolve their own symbols**.
flycast was OK at 25 MiB with 48 of its naomi and network symbols missing; mupen64plus_next was OK one
symbol short. Both would have failed to load on hardware, and RetroArch's `ps4/orbis_gl_forward.c`,
whose maintenance procedure is to read ld.lld's `undefined symbol:` lines and add the thunks they name,
had had nothing to read since. The flag costs nothing real because it exempts **weak** undefined
symbols: `tests/g1-smoke`'s g1mod links with it (its weak `module_start`/`module_stop` pair survives)
and so does g1probe, which imports a function and a data object from the eboot's export library through
a generated stub. A module that means to leave a symbol for its host declares it weak, which is what it
would have had to do under `-pie` too.

### The shape that comes out

The linker script is orbsdk's own `orbis.ld` (doc-9), the same one an executable uses, and lld warns
`cannot find entry symbol _start`: a module has none and its `e_entry` is 0.

Measured on `tests/g1-smoke/build/g1mod`, 2026-09-23. In the linked `.elf` the segments are text; RELRO
(`.data.rel.ro`, `.init_array`, `.fini_array`, `.tdata`, `.dynamic`, `.got`); then RW beginning at
`.got.plt`, followed by `.data.sce_module_param`, `.data` and `.bss`. `orbis-elf` then moves the RELRO
edge so that `.got.plt` ends `PT_SCE_RELRO` and the data segment begins on a page at
`.data.sce_module_param` — the module's counterpart of an executable's `.data.sce_process_param`
(doc-9). `crtlib`'s parameter block is therefore writable (no `const`): a section with no relocations
and no `const` would be read-only and become a separate misaligned segment.

**But no `PT_INTERP`**: lld writes no `.interp` for `-shared` and has no flag to ask for one. The
`.oelf` has **eight** program headers where a `-pie` module had nine.

Exported functions are default-visibility globals, and since the module is a shared object they are in
`.dynsym` as well as `.symtab` — `llvm-readelf --dyn-syms g1mod.elf` gives **1445** defined dynamic
symbols where the `-pie` link gave none. `orbis-elf` publishes the export library from `.symtab`'s
globals and `sceKernelDlsym` finds them; what `.dynsym` now also carries is the module's *imports* bound
by the loader. `__tls_get_addr` is not one of them: a module keeps its own thread-local variables (decision-37).

RetroArch's `ps4/orbis-module.ld` is a GPL-3.0 derivative of OpenOrbis's `link.x` and is not used
(clean-room rule).

## What the loader does

| | measured |
|---|---|
| `sceKernelLoadStartModule` on a `.prx` in `/app0` | returns a handle; relocations applied |
| `DT_INIT` (`_init`) | called at load |
| `module_start` | never called, hidden or default visibility |
| `.init_array` | not walked by the loader |
| `DT_FINI` (`_fini`) | called by `sceKernelStopUnloadModule` |
| after unload | the module is unmapped; calling into it faults (page not present) |

So `crtlib`'s `_init` runs `.init_array` and `_fini` runs `.fini_array` in reverse, both from the
linker's `__init_array_*` and `__fini_array_*` bounds and behind one flag, so each runs at most once and
`_fini` only after `_init`. `__orbsdk_module_init` is exported for a loader that does not call
`DT_INIT`; it is the same once-only walk. A library's own version script may hide it. Since ORB-36 and ORB-57 `_fini` also calls the module's own
`__cxa_finalize(0)` before walking `.fini_array`, the order FreeBSD's `crtbegin.c` uses for a shared
object, so **a module's C++ static destructors do run at unload** (doc-19, `runtime/crt/crtlib.c`).
`__attribute__((destructor))` functions ran even before that change, because they are in `.fini_array`.

## dlopen

`runtime/libc-fixes/src/orbis_dlfcn.cpp` has `dlopen`, `dlclose`, `dlsym`, `dlerror` and `dladdr`. libkernel exports the
first four, and its `dlopen` gives a title nothing (RetroArch's cores on the PlayStation 4, 2026-12-31). Ours use the
`sceKernel*` functions, and differ from FreeBSD's in this:

- The path is a file's. One that is not absolute is under the title's directory (doc-6). Nothing is searched for.
- `RTLD_LAZY`, `RTLD_NOW`, `RTLD_GLOBAL` and `RTLD_LOCAL` change nothing. A module sees what it was linked with.
- `dlsym` finds what a module exports. `RTLD_NEXT` and `RTLD_SELF` give an error.
- `dladdr` gives the module and where it begins, and never a symbol.
- A module that calls `dlopen` has its own list of what is open, because it has its own copy of these functions.

## Not covered

- A module links its own copy of libc, so it has its own heap and its own locale (decision-19). An
  eboot can now publish an export library and the loader binds a module to it, measured on the console —
  so *importing* the host's `malloc`, locale and stdio is unblocked rather than impossible, and what to
  publish is ORB-28's question (decision-23).
- Environment set with `setenv` in the executable is not the module's `environ` (see `orbis_env_get`,
  which reads `/data/orbis-env.txt`).

## What this section said before, and why it was wrong

⚠ **Until 2026-09-23 this document described a module as a PIE, and that was the defect rather than the
document's error alone.** It said a module is linked like an executable with two differences —
`crtlib.o` for `crt1.o`, and `liborbsdk-overrides.a` by name rather than `--whole-archive`. Both halves
were accurate descriptions of what the link did, and of why no core ever ran: `orbis-common.cfg`
supplied `-pie` to both kinds of link, so lld linked every `.prx` as a position-independent executable
and resolved its thread-locals to local-exec. ORB-62, decision-24 and doc-16 have the measurements and
where the flag went.

⚠ **It also said a correction is linked only when the module references a name it defines.** That was
the `--whole-archive`-free musl-era link. Since decision-20 every override is named `$-Wl,-u,<name>` in
`orbis-module.cfg`, which puts it in the undefined set before any archive is read, so each one is pulled
in whether the module mentions it or not.

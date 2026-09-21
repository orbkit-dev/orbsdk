---
id: doc-15
title: Loadable modules (.prx)
type: specification
created_date: '2026-09-21 19:16'
updated_date: '2026-09-21 19:16'
---
ORB-42.3.1. How orbsdk links a loadable module and what the console's loader does with one. Measured on the console on 2026-09-21 (abi/measure/g1-smoke-module-*.klog).

## Linking

A module is linked like an executable with two differences: `crtlib.o` instead of `crt1.o`, and the corrections in `liborbis-compat.a` linked by name rather than `--whole-archive` (as the predecessor's modules were). The sysroot's `orbsdk-module.pc` carries the line:

```
clang --target=x86_64-unknown-freebsd11 --sysroot=<sysroot> <objects> $(pkg-config --libs orbsdk-module) -o mod.elf
create-fself -in=mod.elf -out=mod.oelf --lib=mod.prx --paid 0x3800000000000011
```

lld warns `cannot find entry symbol _start`; a module has none. The linker script is orbsdk's own `orbis.ld` (doc-9). A module's data segment begins with `.data.sce_module_param` on a page, as an executable's begins with `.data.sce_process_param`; `crtlib`'s block is therefore writable (no `const`), since a section without relocations and without `const` would otherwise be read-only and become a separate misaligned segment. The resulting segments have the executable's shape: text; RELRO with `.init_array`, `.dynamic` and `.got`; then `.got.plt`, the parameter block, `.data` and `.bss`.

RetroArch's `ps4/orbis-module.ld` is a GPL-3.0 derivative of OpenOrbis's `link.x` and is not used (clean-room rule).

Exported functions are default-visibility globals. They are in `.symtab`, not `.dynsym`; `create-fself` publishes them and `sceKernelDlsym` finds them.

## What the loader does

| | measured |
|---|---|
| `sceKernelLoadStartModule` on a `.prx` in `/app0` | returns a handle; relocations applied |
| `DT_INIT` (`_init`) | called at load |
| `module_start` | never called, hidden or default visibility |
| `.init_array` | not walked by the loader |
| `DT_FINI` (`_fini`) | called by `sceKernelStopUnloadModule` |
| after unload | the module is unmapped; calling into it faults (page not present) |

So `crtlib`'s `_init` runs `.init_array`, and `_fini` runs `.fini_array` in reverse. Both use the linker's `__init_array_*` and `__fini_array_*` bounds and one flag, so each runs at most once and `_fini` only after `_init`. `__orbsdk_module_init` is exported for a loader that does not call `DT_INIT`; it is the same once-only walk.

## Not covered

- A module links its own copy of libc. Destructors of C++ globals are registered with that copy's `__cxa_atexit` and do not run at unload; nothing calls `__cxa_finalize` for a module. `__attribute__((destructor))` functions do (they are in `.fini_array`).
- Environment set with `setenv` in the executable is not the module's `environ` (see `orbis_env_get`, which reads `/data/orbis-env.txt`).
- `-lorbis-compat` comes before `-lc`, so a correction is linked when the module references a name it defines (`mmap`, `pthread_create`, `stat`); a member nothing in the module references is not linked.

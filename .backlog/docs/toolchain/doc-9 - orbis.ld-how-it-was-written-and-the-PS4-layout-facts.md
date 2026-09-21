---
id: doc-9
title: 'orbis.ld: how it was written and the PS4 layout facts'
type: specification
created_date: '2026-09-21 12:36'
updated_date: '2026-09-21 12:36'
---
`sysroot/ldscripts/orbis.ld` replaces the kit's `orbis-tls.ld` (ORB-4). The kit's script is a derivative of the OpenOrbis SDK's `link.x`, which is GPL-3.0-only. orbis.ld is BSD-2-Clause.

## How it was written

Neither `link.x` nor `orbis-tls.ld` was opened while writing it. There are three sources:

- **The ELF gABI and lld's documented behaviour.** Section-to-segment assignment by flags with `--no-rosegment`, `SORT_BY_INIT_PRIORITY`, `PROVIDE_HIDDEN`, and lld's `__start_`/`__stop_` symbols for sections with C-identifier names.
- **Facts read off working output**, with `llvm-readelf` on binaries that ran on the console. That means section and segment addresses, and what create-fself wrote into the `.oelf`. Those are facts about a file, not expression copied from a script.
- **Interfaces of the tools and libraries involved**:
  - create-fself looks up sections by name. The strings in its binary name `.data.sce_process_param` and `.data.sce_module_param`.
  - libunwind, built without `dl_iterate_phdr`, needs `__eh_frame_start/end` and `__eh_frame_hdr_start/end`. This is its documented bare-metal interface.
  - musl's startup walks `__init_array_start/end` and `__fini_array_start/end`.
  - libc++ finds its overridable functions through `__start___lcxx_override`/`__stop___lcxx_override`.

## The PS4 facts, and what each one looks like when it is wrong

| fact | where it comes from | symptom when violated |
|---|---|---|
| Segments are 16 KiB aligned (`ALIGN(0x4000)`, `-z max-page-size=0x4000`) | the kernel page, ORBIS_ABI_PAGE_SIZE, doc-8 | the loader rejects the image |
| `.data.rel.ro` is the **first** section of the RELRO segment | create-fself ends the text segment where `.data.rel.ro` begins | `rtld: found illegal segment header in /app0/eboot.bin`. The text segment overlaps RELRO. Measured with `.init_array` placed first. |
| `.got.plt` begins on a page and **ends** RELRO | create-fself puts `.got.plt` inside `PT_SCE_RELRO` (0x61000010) | see the next row |
| `.data.sce_process_param` begins on a page and **starts** the data segment | create-fself starts the RW `PT_LOAD` and `PT_SCE_PROCPARAM` (0x61000001) at it | `rtld: segment #2 of "/app0/eboot.bin" is not page aligned`, then `processSpawn() error: 0x80aa001a`, "cannot start the application" |
| `.got` begins on a page | the layout of working output | not measured; kept because working binaries have it |
| `.tdata`/`.tbss` come after a PROGBITS section in RELRO | ELF: a PT_TLS offset must be congruent to its address | a NOBITS `.tbss` first in the segment gets an unrelated file offset |
| `.data.sce_process_param` and `.data.sce_module_param` keep those output names | create-fself finds them by name | no process or module parameters in the SELF |
| `.init_array.*` is collected, ascending by priority, before plain `.init_array` | libc++ 22 constructs std::cout, cerr and clog from `.init_array.100` | SIGSEGV in `basic_ostream::sentry::sentry` before main (OpenGothic, ORB-1) |

## What the old script also got wrong

The kit's script matched only bare section names, so `.init_array.N` was orphaned. It also left about 550 orphan output sections in a typical binary: every `.gcc_except_table.<symbol>` and `.data.<symbol>` from `-ffunction-sections -fdata-sections` builds. orbis.ld collects all of them.

## Verification, 2026-09-21

- `tests/g1-smoke` (g1-smoke-orbis-ld-2026-09-21.klog): the prioritised constructor ran first, std::cout works, and every other check is unchanged.
- The kit's `hello` (orbis-ld-hello-2026-09-21.klog): all checks passed.
- The kit's `triangle` (orbis-ld-triangle-2026-09-21.klog): RADV came up and the swapchain presents.
- OpenGothic narrow, TMPS10023: runs, the saves load, the fps is unchanged (the maintainer checked this on the console).

For each binary, the `.oelf` was checked so that the text PT_LOAD ends where PT_SCE_RELRO begins, and the RW PT_LOAD begins on a 16 KiB boundary.

## A trap found on the way

CMake caches the link flags on the first configure, and a changed toolchain file does not reach an existing cache. An OpenGothic build directory from before ORB-4 went on linking with orbis-tls.ld silently. `tests/opengothic/build.sh` now deletes a cache that names orbis-tls.ld. Both it and `tests/examples/build.sh` refuse to build when the generated link still names it.

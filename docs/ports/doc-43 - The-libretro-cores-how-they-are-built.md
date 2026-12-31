---
id: doc-43
title: 'The libretro cores: how they are built'
type: guide
created_date: '2026-12-31 16:40'
---
`ports/libretro-cores` builds the cores that RetroArch loads. A core is built by its own makefile, as it is for Linux
(`platform=unix`), with the SDK's compiler. Its `.so` is a module for the console after `orbis-elf`.

```sh
ports/libretro-cores/build.sh 2048                            # one core, for the PlayStation 4
ORBSDK_TARGET=prospero ports/libretro-cores/build.sh          # all of them, for the PlayStation 5
```

The results are in `~/.cache/libretro-cores-orbis/out` and `~/.cache/prospero/libretro-cores-prospero/out`. On the
console they go to `/data/retroarch/cores`.

## A core's file

`cores/<name>` has the name of the core's file without `_libretro`, and these lines:

| line | what it is |
|---|---|
| `upstream`, `ref` | the repository and the commit |
| `dir`, `makefile` | where its makefile is, when that is not `Makefile` in the root |
| `options` | what is added to the command line of `make` |
| `flags` | what is added to the compiler's command |

Patches are in `patches/<name>/`, with the `SERIES` that doc-14 describes. **Most cores need none.**

## When a core is built again

When its own file, its patches or `SDK` changed. `SDK` is one line: a number and
the repair in the SDK that the cores need. A person changes it. A change in the SDK alone builds nothing: decision-38. `--force` builds in any case.

## What a makefile does that matters here

- It sets `CFLAGS` itself, so the flags for the console are in `CC`.
- Upstream has code for another PlayStation 4 SDK under `ORBIS`. That macro is undefined, and a core is then a program
  for FreeBSD.
- It hides every name but the core's with a version script. `__orbsdk_module_init` is hidden too, and the module works:
  the console calls `DT_INIT` (doc-19).

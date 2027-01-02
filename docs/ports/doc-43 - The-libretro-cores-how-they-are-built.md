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
console they go to `/data/orbkit/retroarch/cores`.

## A core's file

`cores/<name>` has the name of the core's file without `_libretro`, and these lines:

| line | what it is |
|---|---|
| `upstream`, `ref` | the repository and the commit |
| `licence` | its SPDX name, `LicenseRef-non-commercial`, or `LicenseRef-unclear` |
| `publish` | `no` for a core that is not in a release of RetroArch |
| `submodules` | `yes` when its source has submodules |
| `dir`, `makefile` | where its makefile is, when that is not `Makefile` in the root |
| `options` | what is added to the command line of `make` |
| `ar` | the archiver's operation, for a makefile that has it in `AR` |
| `flags` | what is added to the compiler's command |

Patches are in `patches/<name>/`, with the `SERIES` that doc-14 describes. **Most cores need none.**

## The list of cores, and newer versions

The recipes are the only place with a core's commit and licence. Nothing else is edited by hand.

```sh
ports/libretro-cores/cores.py            # the list as JSON, for a release and for the website
ports/libretro-cores/cores.py --newer    # which cores have something newer upstream
```

A newer commit is taken on purpose, before a release of RetroArch: change `ref`, build the core, and try it on both consoles. The
licence is read from the core's own source when a recipe is added or its `ref` moves, and not from libretro's description. That one
says GPL-3.0 for xrick, whose author writes that there is no permission for the graphics and maps of Rick Dangerous in it.

## When a core is built again

When its own file, its patches or `SDK` changed. `SDK` is one line: a number and
the repair in the SDK that the cores need. A person changes it. A change in the SDK alone builds nothing: decision-38. `--force` builds in any case.

## What a makefile does that matters here

- It sets `CFLAGS` itself, so the flags for the console are in `CC`.
- Upstream has code for another PlayStation 4 SDK under `ORBIS`. That macro is undefined, and a core is then a program
  for FreeBSD.
- It hides every name but the core's with a version script. `__orbsdk_module_init` is hidden too, and the module works:
  the console calls `DT_INIT` (doc-19).

## ScummVM

Tried on both consoles on 2027-01-01 with Might and Magic I. Without a debugger overlay (`component_imgui=0`), because that one draws with
OpenGL. `USE_IMGUI=` on the command line is not the same: it switches the overlay off in one half of the build only, and the link fails.

The core needs ScummVM's data in `system/scummvm`: `extra/` for the engines and `theme/` for its windows. `make datafiles` in
`backends/platform/libretro` packs them into `scummvm.zip`. **On a Mac that archive has no `theme/`**, because the script uses an expression that
only GNU grep takes; the files are the ones that `dists/scummvm.rc` names in `gui/themes`.

A game starts from a file `<name>.scummvm` beside its files, which contains the game's id, such as `mm1`.

When an engine cannot go on, for example because a file of the game is missing, ScummVM calls `exit`, and RetroArch ends with it. Upstream does
this on every system.

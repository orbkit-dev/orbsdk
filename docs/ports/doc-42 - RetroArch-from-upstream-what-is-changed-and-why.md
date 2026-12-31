---
id: doc-42
title: 'RetroArch from upstream: what is changed and why'
type: guide
created_date: '2026-12-31 16:00'
---
**Status: on 2026-12-31 the menu, the pad and downloads work on both consoles. Games and sound work on the
PlayStation 4. No core has been built for the PlayStation 5.**

`ports/retroarch/build.sh` builds upstream's pinned commit with upstream's own `configure` and `make`. To them the
console is a FreeBSD with SDL2 (`OS=BSD`). Upstream has code for another PlayStation 4 SDK under `ORBIS`, so that macro
is undefined for this build.

```sh
ports/retroarch/build.sh --deploy --host <ip>                            # a package, ORBS10001
ORBSDK_TARGET=prospero ports/retroarch/build.sh --deploy --host <ip>     # a title's directory
```

It builds the program only. Nothing in the SDK starts this build, and it does not start a build of the cores.

## The changes

| change | why |
|---|---|
| patch 0001, a context driver | upstream has Vulkan in an SDL3 window, and OpenGL only in an SDL2 one |
| patch 0002, `.prx` | the name that a core's file ends in |
| patch 0003, `_POSIX_C_SOURCE` | FreeBSD's `time.h` hides `CLOCK_REALTIME` at the value that upstream asks for |
| patch 0004, evdev | the consoles have none, and upstream leaves out the PlayStation 4 only |
| `launch.c` | a console starts a program without a home directory, a log or settings |
| `gl.c` | `glPolygonMode`, until the SDK has a `libGL` |

`vkGetInstanceProcAddr` is asked for by name at the link. SDL refers to it weakly, and a weak reference takes nothing out
of an archive; without the option the program ends with "linked without a Vulkan driver".

## Files on the console

Everything is under `/data/retroarch`, in the directories that upstream uses on a desktop, and games are in `roms`.
`launch.c` makes the directories that a person copies files to, and writes the first settings when there is no
`retroarch.cfg`. The fork kept saved games in `savefiles` and `savestates`; here they are in `saves` and `states`.

The icon is the invader from upstream's `media/`, on a background of ours.

RetroArch names buttons by the Nintendo layout: its A is Circle and its B is Cross.

## What is missing

- **OpenGL on the PlayStation 5.** SDL2 has only Vulkan there, so a core that draws with OpenGL does not run.
- **The list of cores to download.** It stays off while the published cores are older than the ones that we build.

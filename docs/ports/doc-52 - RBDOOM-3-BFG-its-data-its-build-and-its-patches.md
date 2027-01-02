---
id: doc-52
title: 'RBDOOM-3-BFG: its data, its build and its patches'
type: guide
created_date: '2027-01-01 00:50'
---
**It runs on both consoles (2027-01-01): a new game starts, and the engine ends without an error. A saved game after a restart is not
confirmed yet.**

`ports/doom3bfg/build.sh` builds the engine of Doom 3 BFG Edition from upstream's commit of 2026-08-07. The last release is more
than a year older. The picture is made with Vulkan, by Mesa's driver on both consoles.

## Files on the console

| path | what |
|---|---|
| `/data/orbkit/doom3bfg/base/` | the directory `base` of an installed Doom 3 BFG Edition, 7.9 GB, copied by the player |
| the same directory | settings, saved games, and what the engine computes from the game's data |
| `/app0/base/` | in the package: the engine's own materials, scripts and maps, and the compiled shaders in `renderprogs2/spirv` |

The engine reads the package's directory before the player's.

## What the build needs

Two compilers run on the computer that builds:

- **dxc**, for the shaders. The script takes it from `PATH`, or from the pinned nixpkgs.
- **ISPC**, for one library that compresses textures. The script fetches upstream's release and checks its hash. The one in
  nixpkgs makes only ARM code on an ARM Mac.

The script also builds upstream's ShaderMake for this computer and runs it with the options of `neo/shaders/CMakeLists.txt`.

FFmpeg is left out: the engine's own decoder reads the game's Bink films. OpenAL is a portlib (doc-13).

## Patches

| patch | why |
|---|---|
| 0001 | a cross build leaves out the map compiler and the step that compiles the shaders, which run on the computer that builds |
| 0002 | a second directory for the engine's own files, because the package is not beside the player's data |
| 0003 | the Vulkan driver is in the program, and upstream looks for a library; the display takes RGBA images and upstream asks for BGRA |
| 0004 | no signal handlers, because they hide the runtime's crash report |
| 0005 | 192 KB of text buffers were thread-local, and the PlayStation 4 takes each thread's block from a small memory of its own: the creation of a thread failed |
| 0006 | the images of a level went to the GPU in one command buffer of 3.6 million dwords, and our driver takes 524288 |
| 0007 | the render targets are made several times at the start, and the old ones stayed until some frames later |

`launch.cpp` gives the engine its two directories, the full screen and the controller.

## Memory and loading

The first level, `game/mars_city1`, needs 41 s to load on the PlayStation 4 and 8 s on the PlayStation 5, from the log of one run on
each. The driver's 1 GiB for the GPU on the PlayStation 4 was too small: 942 MiB were in use before the menu. It is 2 GiB now.

The log has many lines `Couldn't load image: env/maps/...`. These are light probes that a person can compute with the engine on a
computer, and the game's data does not have them.

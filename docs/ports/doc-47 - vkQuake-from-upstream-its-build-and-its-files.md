---
id: doc-47
title: 'vkQuake from upstream: its build and its files'
type: guide
created_date: '2026-12-31 20:10'
---
**It runs on both consoles (2026-12-31).**

`ports/vkquake/build.sh` builds release 1.38.0 with upstream's own meson files and the SDK's cross file. It is the first program
here that does so.

| what | why |
|---|---|
| patch 0001 | curl can be left out. The game downloads mods with it, and the SDK has none. |
| patch 0002 | the screen keyboard does not open by itself at the start |
| `launch.c` | the working directory, which the game takes for its base directory, and the console's one screen mode |
| `vulkan.pc`, written by the script | the driver with its entry points, under the name that upstream asks for (doc-12) |
| `sdl2.pc`, written by the script | the SDK's without Mesa's OpenGL, which this game does not use |
| `-D_WITH_GETLINE` | FreeBSD 11 declares `getline` only for a program that asks for it |

The shaders are compiled on the computer that builds, so `glslangValidator` and `spirv-opt` are needed there.

## Files on the console

| path | what |
|---|---|
| `/data/orbkit/vkquake/id1/pak0.pak`, `pak1.pak` | the game, copied by the player, with names in small letters. The shareware version has the first only. |
| `/data/orbkit/vkquake/id1/music/track02.wav` to `track11.wav` | the music of the disc, optional. Only WAV: the SDK has no library for the other formats. |
| `/data/orbkit/vkquake/` | settings and saved games, and a folder for each mod |

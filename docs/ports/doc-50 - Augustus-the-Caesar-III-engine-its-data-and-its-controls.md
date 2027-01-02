---
id: doc-50
title: 'Augustus, the Caesar III engine: its data and its controls'
type: guide
created_date: '2026-12-31 21:30'
---
**It runs on both consoles (2026-12-31). A saved game after a restart has not been checked.**

`ports/augustus/build.sh` builds upstream's release 4.0.0 with SDL2, SDL2_mixer and zlib; expat and libpng are in upstream's
tree. One patch gives the game the controller. `launch.c` names the directory of the game's data, and leaves out upstream's
handler for crashes, so that the console writes its own report.

The script packs the engine's pictures with upstream's packer, which it first builds for this computer: 24 files in place of
1684.

## Files on the console

Everything is in `/data/orbkit/augustus/`: the files of an installed Caesar III, copied by the player, and the game's settings and
saved games. The programs (`.exe`, `.dll`) are not needed. The package has only the engine's own files.

The first settings enlarge the picture to 150 %, for a television. The player changes that in the game.

## Controls

| button | what |
|---|---|
| left stick, D-pad | move the cursor; faster with R1, slower with L1 |
| Cross, Circle | left and right mouse button |
| right stick | scrolls the map and lists |
| L2, R2 | turn the map |
| Triangle, Square | faster and slower game |
| Options | pause |
| touchpad | next legion |

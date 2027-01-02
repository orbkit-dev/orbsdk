---
id: doc-49
title: 'Heroes of Might and Magic II: its data and its controls'
type: guide
created_date: '2026-12-31 20:55'
---
**The free demo runs on both consoles, with picture and sound (2026-12-31). A saved game after a restart and the full game are
not checked yet.**

`ports/fheroes2/build.sh` builds release 1.1.19 of upstream's engine with SDL2, SDL2_mixer and zlib. One patch: the console
starts with the controller and has the game's own keyboard on the screen, as upstream does for the Vita and the Switch.
`launch.c` gives the game a directory for its files and writes the first settings.

## Files on the console

| path | what |
|---|---|
| `/data/orbkit/fheroes2/data/` | the files of the game's `DATA` directory, copied by the player |
| `/data/orbkit/fheroes2/maps/` | the files of the game's `MAPS` directory |
| `/data/orbkit/fheroes2/files/save/` | saved games |
| `/data/orbkit/fheroes2/fheroes2.cfg` | the settings |

The package has upstream's own files: pictures, maps, translations and the instruments for the music. The game's data is not in
it. **The README of the instruments allows no commercial use of drum set 25 and of the pistol sounds.**

## Controls

| button | what |
|---|---|
| left stick | moves the cursor; faster while R1 is held |
| Cross, Circle | left and right mouse button |
| right stick | scrolls the map |
| D-pad left, right, down | next hero, next town, default action |
| Square, Triangle | end turn, cast a spell |
| Options | opens the hero or the town, confirms |

The buttons stand for keys, so they do something else in some menus.

**The speed of the cursor is `controller pointer speed` in the settings file**, from 1 to 100; the game has no menu for it.
Upstream's 10 needs 4.3 seconds from the left edge to the right one at 960x540 and 8.6 seconds at 1920x1080. On a
television 10 was too slow and 40 too fast, so the first settings have 20. The game asks for the resolution at its first start.

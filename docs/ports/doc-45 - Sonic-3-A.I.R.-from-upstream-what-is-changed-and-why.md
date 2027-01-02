---
id: doc-45
title: 'Sonic 3 A.I.R. from upstream: what is changed and why'
type: guide
created_date: '2026-12-31 17:30'
---
**It runs on both consoles. Saved games load after a restart (2026-12-31); the remastered soundtrack plays, and the system menu
closes the game without an error (2027-01-02, built with the public SDK 1.0.0-rc2).**

`ports/sonic3air/build.sh` builds upstream's sources at the commit of a release. The fork had about 3800 changed lines. Most
were a copy of OpenGL's function names, packaging and logging, and the SDK has all three now.

| what | why |
|---|---|
| patch 0001, one line | upstream stops on a system that it has no name for. As Linux, FreeBSD gets all of its desktop code. |
| patch 0002, one line | upstream's Linux means curl, which the SDK does not have |
| patch 0003 | upstream's own later repair of a build without ImGui |
| `CMakeLists.txt` | upstream's builds its own SDL and links curl. This one has the same source files and the SDK's libraries. |
| `launch.c` | a home directory, and the first settings |
| `config.json` | the window's size, and where the ROM is |

The data (`gamedata.bin`, `scripts.bin` and the others) is taken from the same release, by its hash. The fork built upstream's
program for the laptop first, to make the data with it, and that needed more patches.

## Files on the console

| path | what |
|---|---|
| `/data/sonic3air/Sonic_Knuckles_wSonic3.bin` | the ROM of the Steam release, copied by the player. It is never in a package. |
| `/data/sonic3air/savedata/` | settings, saves, mods and `logfile.txt`, as with the fork |
| `/data/sonic3air/savedata/data/audioremaster.bin` | the remastered soundtrack, optional. The fork looked in `/data/sonic3air`. |

The game adds `Sonic3AIR` to its data directory. `launch.c` writes upstream's `redirect.json` in `.home/Sonic3AIR`, which sends it
to `savedata`.

The soundtrack is 132 MB and not in the package. Players get it from upstream's server,
`https://sonic3air.org/download/audioremaster.bin`, the address that the game itself has for it. The file that was tried is from
`sonic3air_web_data.zip` of release v26.03.28.0-stable; the two differ in three bytes of the header, which are the date.

## Licence

The program is GPL-3.0. Its emulation of the PSG sound chip comes from Genesis Plus GX, whose terms do not allow selling it or using it
in a commercial product. The package has these terms in `licenses/sound`.

## Differences from the fork

- **The online features are upstream's**, so the game can ask its server for updates. The fork had them off.
- There is no download of the remastered soundtrack in the game, and no developer mode.

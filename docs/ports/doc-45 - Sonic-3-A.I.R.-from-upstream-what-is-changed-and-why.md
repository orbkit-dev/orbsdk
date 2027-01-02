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
| patch 0002 | upstream ignores curl's result, so an error page or half a file became the soundtrack. Now the file gets its name when it is complete. |
| patch 0003 | upstream's own later repair of a build without ImGui |
| `libraries.sh`, `entropy.c` | curl and mbedTLS for the download of the soundtrack, because upstream's server has HTTPS only |
| `CMakeLists.txt` | upstream's builds its own SDL. This one has the same source files and the SDK's libraries. |
| `launch.c` | a home directory, and the first settings |
| `config.json` | the window's size, and where the ROM is |

The data (`gamedata.bin`, `scripts.bin` and the others) is taken from the same release, by its hash. The fork built upstream's
program for the laptop first, to make the data with it, and that needed more patches.

## Files on the console

| path | what |
|---|---|
| `/data/orbkit/sonic3air/Sonic_Knuckles_wSonic3.bin` | the ROM of the Steam release, copied by the player. It is never in a package. |
| `/data/orbkit/sonic3air/savedata/` | settings, saves, mods and `logfile.txt`, as with the fork |
| `/data/orbkit/sonic3air/savedata/data/audioremaster.bin` | the remastered soundtrack, optional |

The game adds `Sonic3AIR` to its data directory. `launch.c` writes upstream's `redirect.json` in `.home/Sonic3AIR`, which sends it
to `savedata`.

The soundtrack is 132 MB and not in the package. From version 01.01 the game downloads it from its options menu, from
`https://sonic3air.org/download/audioremaster.bin`; a player can also copy the file. Tried on both consoles on
2027-01-02: the whole file came in 48 s on the PlayStation 4 and 37 s on the PlayStation 5, and it was upstream's. A missing file and
certificates that are of another host, self-signed or of an unknown authority were refused on both, an expired one on the
PlayStation 5 (on the PlayStation 4 the server with it did not answer).

curl has HTTP and HTTPS only, and no change. It trusts the authorities in `cacert.pem`, Mozilla's list as curl's project publishes it
(MPL-2.0), which is in the package. A console whose clock is wrong refuses the server. mbedTLS takes its random numbers from
`arc4random_buf`, the console's generator, because a title may not have `/dev/random`. Both are built here and not in
`ports/libraries`, because no other port needs them yet.

The file that was tried is from
`sonic3air_web_data.zip` of release v26.03.28.0-stable; the two differ in three bytes of the header, which are the date.

## Licence

The program is GPL-3.0. Its emulation of the PSG sound chip comes from Genesis Plus GX, whose terms do not allow selling it or using it
in a commercial product. The package has these terms in `licenses/sound`.

Version 01.00 had its directory in `/data/sonic3air`. `launch.c` moves it at the first start, if there is no new one.

## Differences from the fork

- **The online features are upstream's**, so the game can ask its server for updates. The fork had them off.
- There is no developer mode.

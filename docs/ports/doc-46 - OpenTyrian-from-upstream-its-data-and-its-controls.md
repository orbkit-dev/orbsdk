---
id: doc-46
title: 'OpenTyrian from upstream: its data and its controls'
type: guide
created_date: '2026-12-31 19:40'
---
**It runs on both consoles, without a patch (2026-12-31). A saved game after a restart is not checked yet.**

`ports/opentyrian/build.sh` builds upstream's sources at the pinned commit over the SDK's SDL2. `launch.c` gives the game a
directory for its files and writes the first settings. The network game is left out, because the SDK has no SDL2_net.

## Files on the console

| path | what |
|---|---|
| `/data/orbkit/opentyrian/data/` | the files of Tyrian 2.1, with names in small letters, copied by the player |
| `/data/orbkit/opentyrian/` | `opentyrian.cfg`, `tyrian.sav` and the game's other files |

**The data is not in the package.** Upstream calls it freeware and has it in its own releases, and those files work here as they
are. The `license.doc` among them is the older one of Epic MegaGames, which forbids copies. Whether a published package has the
data is the maintainer's decision.

## Controls

The first six buttons are the game's default, which puts its menu and its pause on L1 and R1. `launch.c` writes others, once, and
the player changes them in the game's setup.

| button | in the game | in a menu |
|---|---|---|
| left stick, D-pad | move | move |
| Cross | fire | confirm |
| Circle | change the fire mode | back |
| Square, L1 | left sidekick | |
| Triangle, R1 | right sidekick | |
| Options | menu | confirm |
| touchpad | pause | back |

The picture fills the height of the screen at 4:3, as on a monitor of its time.

Version 01.00 had its directory in `/data/opentyrian`. `launch.c` moves it at the first start, if there is no new one.

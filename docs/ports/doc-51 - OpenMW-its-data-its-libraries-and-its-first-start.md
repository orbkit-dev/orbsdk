---
id: doc-51
title: 'OpenMW: its data, its libraries and its first start'
type: guide
created_date: '2027-01-01 00:30'
---
**It runs on both consoles (2027-01-01): a new game, a saved game after a restart, and leaving through the menu.**

`ports/openmw/build.sh` builds upstream's release 0.52.0. OpenGL is Mesa's on both consoles.

## Files on the console

Everything is in `/data/orbkit/openmw/`. The player copies `Morrowind.ini` and the directory `Data Files` of an installed Morrowind
there. The programs (`.exe`, `.dll`) are not needed. The package has only the engine's own files.

At the first start `launch.cpp` does the work of upstream's launcher. It makes `openmw.cfg` from `Morrowind.ini` with
upstream's importer, and it writes the first `settings.cfg`. After that both files are the player's.

- **`encoding`** in `openmw.cfg` is `win1252`, which is right for the English, French, German, Italian and Spanish game. The
  Polish game needs `win1250` and the Russian one `win1251`. The player changes that line.
- **`controller menus = true`** is in the first settings because of messages that wait for an answer, for example after a
  change of the language. Upstream stops the controller's cursor while such a message is open. Without these menus the
  player cannot close it, and the game looks frozen.
- The game writes its settings when it ends. A game closed from the system menu loses the changes.
- `skip-menu=1` and `start=Seyda Neen` in `openmw.cfg` start the game past the making of the character, for a test.

## Libraries

`ports/openmw/libraries.sh` builds 13 libraries into a prefix of their own, and `ORBSDK_EXTRA_PREFIXES` makes the toolchain
file look there. They are not portlibs, because no other program uses them yet, and each portlib is in every release of the
SDK. Where OpenMW names a version, it is that version. Their licence texts are in the prefix.

Two have patches, in `ports/openmw/patches/`: OpenSceneGraph gets the addresses of OpenGL from EGL, and MyGUI's strings use
the character types that libc++ has. FFmpeg reads only the formats of Morrowind and of common music files.

OpenAL is a portlib, `openal-soft`, because RBDOOM-3-BFG uses it too.

## What differs from upstream on a console

- **No crash catcher.** The console writes its own report.
- **No Collada models.** Morrowind has none, and the library for them would be one more to build.
- **The program ends without its static destructors.** Those of OpenSceneGraph use objects that others have already deleted,
  and the console shows an error after a game that ended well.
- **On the PlayStation 4 the database of navigation meshes has no file locks.** SQLite refused every write after
  the first ("attempt to write a readonly database"), and the game made the meshes again at each start. The likely cause is
  SQLite's check that nobody replaced the file: it compares file numbers, and this console's disk has none (doc-5). One
  thread uses the database, so it needs no locks.

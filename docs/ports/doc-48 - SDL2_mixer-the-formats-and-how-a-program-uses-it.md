---
id: doc-48
title: 'SDL2_mixer: the formats and how a program uses it'
type: guide
created_date: '2026-12-31 20:45'
---
**A library of the SDK for both consoles, from upstream's release without a patch. Heroes of Might and Magic II plays its sound
with it on each (doc-49, 2026-12-31). OGG, MP3 and FLAC have not been heard on a console yet.**

| format | what reads it |
|---|---|
| WAV, AIFF, VOC | SDL2_mixer itself |
| OGG Vorbis | stb_vorbis |
| MP3 | minimp3 |
| FLAC | dr_flac |
| MIDI | TiMidity, with instruments that the program supplies |

All of these are in SDL2_mixer's own sources, so it needs SDL2 only. Opus, WavPack and tracker music (MOD, XM and others) need
libraries that the SDK does not have.

**MIDI is silent without instruments.** TiMidity reads a configuration file and GUS patches. The program names the file with
`Mix_SetTimidityCfg()` or with `TIMIDITY_CFG` in the environment, because a console has none of the usual places.

## Use

```cmake
find_package(SDL2 CONFIG REQUIRED)
find_package(SDL2_mixer CONFIG REQUIRED)
target_link_libraries(game PRIVATE SDL2_mixer::SDL2_mixer-static SDL2::SDL2-static)
```

Another build system asks pkg-config for `SDL2_mixer`.

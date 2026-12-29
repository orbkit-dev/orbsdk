---
id: decision-5
title: Target flags live in a clang config file
date: '2026-09-20 21:12'
status: accepted
---

## Context

The compile line is currently owned by a 632-line CMake file, so every consumer that is not CMake has
to transcribe it. `RetroArch/Makefile.orbis` says so in its own header: the flags are a transcription
of `ps4-openorbis.cmake`, that file is normative, this one cannot include it, and when one changes the
other changes. That is 968 lines kept in lockstep by hand, and the comment still names the
pre-2026-09-18 location. Meson gets a `sed`-materialised `orbis.ini`. Shell consumers get
`orbis-env.sh`.

Emscripten, devkitPro and Zig all put the flags in the **compiler driver** — `emcc`,
`-specs=switch.specs`, `zig cc -target` — which is why `CC=emcc ./configure` works at all.

Clang has had config files for exactly this since long before this project started. An executable
named `<triple>-clang` auto-loads `<triple>-clang.cfg`; `<CFGDIR>` makes paths relocatable; and
`$`-prefixed entries are linker-only and are placed after inputs.

## Decision

Target flags live in a clang config file. The build system, whichever one a port uses, learns the
target by invoking `orbis-clang`.

Ship thin wrappers beside it: `orbis-clang++`, `orbis-pkg-config` (forcing `PKG_CONFIG_LIBDIR` at the
sysroot), `orbis-cmake`, a `CMAKE_SYSTEM_NAME Orbis` Platform module holding `orbis_create_eboot` and
`orbis_create_pkg`, and a meson cross file **shipped as a file** rather than templated.

## Consequences

- One file replaces the toolchain file's flag section, `Makefile.orbis`'s transcription,
  `orbis.ini.in` plus its `sed` step, and `orbis-env.sh`.
- `CC=orbis-clang ./configure` and `make CC=orbis-clang` work for ports with no CMake at all.
- The RetroArch diff is the measurement that proves or disproves this decision (ORB-15), and it is
  what makes the stanza upstreamable (ORB-30).
- All four platform macros stay defined, because names here are read by tools nobody in this
  organisation wrote. New code uses `__ORBIS__`. ⚠ Which four is contested: the unreserved `-DORBIS`
  means something else in libretro (ORB-72). That is a question about one name, not about the rule.
- Depends on knowing exactly what clang's FreeBSD driver already adds, so the config file neither
  duplicates nor fights it (ORB-8, measured 2026-09-20). The driver adds `--eh-frame-hdr`,
  `--hash-style=both`, `-dynamic-linker`, the crt objects from `<sysroot>/usr/lib` and
  `-lgcc -lgcc_s -lc` — the last of which it emits even under `--rtlib=compiler-rt`. All of it is
  moot under `-nostdlib`, which this link line already uses, so the config file supplies the crt
  and libraries itself and the driver contributes only the three link flags.
  ⚠ An earlier version of this entry said `-fuse-init-array` must be explicit because the driver
  defaults to `.ctors` below FreeBSD 12. Measured at LLVM 22.1.8 that is not true — `freebsd11`
  and `freebsd12` both emit `.init_array`. The flag is kept for explicitness, not necessity.
- **What would reverse this**: clang dropping config files, or a consumer that cannot be made to invoke
  a driver at all. Neither is in sight; a build system that only reads a CMake toolchain file is served
  by `orbis-cmake`, not by moving the flags back.

---
id: decision-15
title: 'Target x86_64-unknown-freebsd11 with a 32-bit wchar_t, conditional on gate G2'
date: '2026-09-21 10:04'
status: accepted
---

## Context

Two coupled choices: the triple clang compiles for, and the width of `wchar_t`, which the triple sets.
Both become irreversible once libraries built with them are in a binary cache other people link
against. Four options were measured and compared in doc-7: `x86_64-pc-freebsd12-elf` (what every build
used), `x86_64-unknown-freebsd11`, `x86_64-scei-ps4`, and `x86_64-unknown-freebsd9`.

The evidence that decided it, all from 2026-09-21 with the pinned clang 22.1.8:

- M1: all 84 Sony struct layouts that compile are byte-identical under `scei-ps4` and `freebsd11`.
- M2: the whole sce surface touching `wchar_t` is five pointers and one field in a struct M1 proved
  identical; `char16_t` in our own sce headers is enough.
- The ports in this organisation never compare the value of `__FreeBSD__`; every version check reads
  `__FreeBSD_version` from `sys/param.h`, which comes from the header set (decision-3).
- `scei-ps4`'s driver refuses `-fuse-ld`, runs `orbis-ld` with full LTO, expects Sony's
  `target/include` layout, emits constructors into `.ctors`, and assumes 32-byte `operator new`
  alignment — each a thing to impersonate or to get right in a linker script.
- Upstream code already keys Sony-specific paths on `__SCE__` (SDL2's audio conversion, RetroArch's
  hash), which `scei-ps4` would activate against headers that are not Sony's.

The width of `wchar_t` is fixed by the C library, not chosen independently of it: FreeBSD's libc
(decision-4's option C.1) is 32-bit; Sony's `libSceLibcInternal` (its fallback C.2) is 16-bit.

## Decision

Target `x86_64-unknown-freebsd11`, with a 32-bit `wchar_t`.

**Was conditional on gate G2; unconditional since 2026-09-22.** The one reason to reopen this was G2
falling back to C.2, at which point `wchar_t` would have to be 16-bit and `x86_64-scei-ps4` would
become the coherent target. decision-22 closed G2 on C.1, so that reason is gone: the FreeBSD libc is
the C library and its `wchar_t` is 32-bit.

**Cheaply reversible until the first published binary cache.** The irreversibility lands when other
people's ports link against a width, not when the flag changes. No binary cache and no ports built
against this SDK are published before G2 is resolved; until then, reversing this is a rebuild, not a
migration.

## Consequences

- Compiler and headers agree: both say FreeBSD 11, and both are before the ino64 change that
  reshaped `struct stat` and `struct dirent` in 12.0. The previous triple predefined `__FreeBSD__ 12`
  beside 11.4 headers — harmless while nothing read it, and the kind of harmless that becomes a
  silent ABI error the first time a port writes `#if __FreeBSD__ >= 12`.
- `wchar_t` stays the width everything has been built with, and the width every Unix program assumes.
- The driver stays boring: `ld.lld`, `--sysroot`, `.init_array`, no Sony layout to impersonate.
- `__ORBIS__` is not predefined by this triple and is defined explicitly, as before. `__SCE__` is not
  defined at all, deliberately: code keyed on it assumes Sony's toolchain.
- The SDK's own libc.a stays 16-bit inside until the C library is ours, so `orbis_wchar32.c` and the
  `libc16_*.o` objects stay necessary until Phase 2 — as they were under the previous triple.
- The predecessor repositories keep `x86_64-pc-freebsd12-elf` until they merge in (ORB-22). One triple
  per program still holds, because nothing links orbsdk objects into a predecessor build or the other
  way round except through the prebuilt overlay and kit runtime, which are C and do not use `wchar_t`
  across the boundary.
- Separately and not decided here: nothing builds for the PS4's Jaguar CPU (`-march=btver2`). doc-7
  records it as a measurement to make, not an assumption.

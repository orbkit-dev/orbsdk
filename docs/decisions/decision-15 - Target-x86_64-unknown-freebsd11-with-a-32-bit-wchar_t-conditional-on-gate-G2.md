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

That clause now hangs on the cache alone: G2 *is* resolved (decision-22), so the remaining protection
is simply that nothing has been published yet. ORB-14 and ORB-23 are the tasks that spend it — the
vcpkg triplet and the nightly binary cache — and after either of them this is a migration.

⚠ **The title still reads "conditional on gate G2" and is wrong.** It is left alone because the id is
the citation contract — `plan.md`, doc-7 and decision-22 all cite `decision-15`, and nothing cites the
filename — and `backlog decision` has no command to change a title. Read the Decision, not the title.
`abi/orbis_abi.h` repeats the stale phrase in a comment.

## Consequences

- Compiler and headers agree: both say FreeBSD 11, and both are before the ino64 change that
  reshaped `struct stat` and `struct dirent` in 12.0. The previous triple predefined `__FreeBSD__ 12`
  beside 11.4 headers — harmless while nothing read it, and the kind of harmless that becomes a
  silent ABI error the first time a port writes `#if __FreeBSD__ >= 12`.
- `wchar_t` stays the width everything has been built with, and the width every Unix program assumes.
- The driver stays boring: `ld.lld`, `--sysroot`, `.init_array`, no Sony layout to impersonate.
- `__ORBIS__` is not predefined by this triple and is defined explicitly, as before. `__SCE__` is not
  defined at all, deliberately: code keyed on it assumes Sony's toolchain.
- **The cost this decision accepted, and paid:** the SDK's own libc.a was 16-bit inside, so
  `orbis_wchar32.c` with its width table, the `libc16_*.o` objects and the `tools/check-wchar-link.sh`
  that guarded the link were all necessary until Phase 2 replaced the libc. ORB-58 deleted every one of
  them — FreeBSD's libc is 32-bit throughout and the sysroot has no `usr/lib/libc16/`. Recorded because
  the bill was paid rather than waived.
- One triple per program still holds. The predecessor repositories kept `x86_64-pc-freebsd12-elf`, which
  was safe because nothing linked orbsdk objects into a predecessor build or the other way round except
  through the prebuilt overlay and kit runtime, which are C and do not use `wchar_t` across the
  boundary. ORB-22 is done and both are archived (ORB-42.5), so there is no second triple in the org.
- Separately and not decided here: nothing builds for the PS4's Jaguar CPU (`-march=btver2`). doc-7
  records it as a measurement to make, not an assumption.

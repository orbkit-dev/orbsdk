---
id: decision-34
title: 'The names behind the stubs come from orbabi, ps5rs''s included'
date: '2026-12-29 21:00'
status: accepted
---
## Context

A stub needs the name of each function it offers. orbsdk took names from ps4libdoc and from orbdata's
hand-written files, and refused `ps5rs` because that project is GPL-2.0-only. orbabi, whose headers the
PS5 sysroot ships (decision-32), does use `ps5rs`. So the sysroot declared the functions of `libSceAgc`
and `libSceAgcDriver` and had no library to link them from, and two names SDL2 needs were added by hand.

## Decision

`nids/` is generated from the pinned orbabi's name lists first, for both consoles, and from ps4libdoc for
what orbabi does not cover: it lists 43 libraries of each console, and `nids/prospero` has 529. There is one
rule on sources, orbdata's: a name is taken alone, without prototype or description, it has to hash to the
NID of an export of Sony's module, and its source is credited (`nids/NOTICE.md`).

The maintainer holds that the names are Sony's, so the GPL of a project that lists them does not cover them.
⚠ That is not a legal opinion. Whether a compiled list has rights of its own was not examined.

The alternatives were to keep `ps5rs` out and look for the names in Sony's files, which may not have
all of them, or to take only the names Mesa calls, which keeps two rules and a list to maintain.

## Consequences

Moving orbabi's pin means generating `nids/` again. That changes the stubs, so every portlib is rebuilt.
`nids/` stays in this repository: it holds which library and module an export belongs to, for every module of
the firmware, and orbabi does not.

**What would reverse this:** a claim on the list, or advice that it is covered; the names marked
`from ps5rs` in orbabi then go. When orbdata lists the exports of every module, `nids/` itself can go.

---
id: decision-30
title: >-
  A PS5 build defines __PROSPERO__ and never __ORBIS__, and __ORBSDK__ names
  what both share
date: '2026-12-29 10:36'
status: accepted
---
## Context

The PS4 target defines `__ORBIS__`, `ORBIS`, `__PS4__` and `PS4`. Ports and this tree test them for
two different reasons: the code is about the PS4, or the code is about a Sony console reached through
orbsdk. A PS5 build has to answer both.

## Decision

- A PS5 build defines `__PROSPERO__`. It defines none of `__ORBIS__`, `ORBIS`, `__PS4__`, `PS4`.
- Both targets define `__ORBSDK__`, for code that is true of both.

The alternative was to define `__ORBIS__` on PS5 too, so that ports compile sooner. It was declined
because the PS4 arms carry measured PS4 facts and `sceGnm` calls. Those would compile silently on a
console where nobody has measured them.

## Consequences

Each port needs its conditions reviewed before it builds for PS5, and some changed to `__ORBSDK__`.
`abi/orbis_abi.h` already refuses to compile without a PS4 macro, so it cannot be used on PS5 by
accident.

**What would reverse this:** ports needing the PS4 arm almost everywhere, with measurements showing
that the PS4 facts hold on PS5.

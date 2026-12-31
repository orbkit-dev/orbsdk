---
id: decision-38
title: A change in the SDK does not build the cores again
date: '2026-12-31 16:40'
status: accepted
---
## Context

RetroArch has over a hundred cores, and building all of them takes hours. A module contains the SDK's C library, so in
principle every change in the runtime changes every core. The portlibs work that way: their stamp has the sysroot's hash,
and a changed sysroot means a rebuild (decision-17).

## Decision

`ports/libretro-cores/SDK` has a number and the repair in the SDK that the cores need. A person changes it. A core is built again when its own files
or that line change. No check of the SDK builds the cores.

## Consequences

- Work on the SDK stays fast. The maintainer asked for this.
- **A repair in the runtime does not reach the cores by itself.** Someone has to know that it matters to them, and change
  `SDK`. Until then the published cores have the old defect.
- Nothing checks that the SDK that is installed has that repair. Cores for publishing are built from `main`.

## What would reverse it

One C library for the whole process (orb-80): a core would then have nothing of the SDK in it that changes. Or cores that
build in minutes.

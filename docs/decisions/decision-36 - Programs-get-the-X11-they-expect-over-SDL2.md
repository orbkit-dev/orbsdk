---
id: decision-36
title: Programs get the X11 they expect, over SDL2
date: '2026-12-30'
status: accepted
---

## Context

Many games have their own window code for Windows, macOS and Linux, and no place for another system. Tempest,
OpenGothic's engine, is one, and its author does not want SDL2 in it. We had a hook of 33 lines in a fork of the engine
and an implementation of its platform interface over SDL2. Both serve one engine.

## Decision

`runtime/x11` is a small libX11 and libXcursor over the SDK's SDL2, with `VK_KHR_xlib_surface` over the driver's own
surface. A program's Linux code then builds and runs unchanged. The headers are X.Org's, pinned in `x11.lock`. What it
has and what it does not is in doc-39. A program gets it only when it links it, and nothing else sees the headers: a
build system that finds X11 by itself would start to use what is not there.

The alternatives were to keep a hook for each engine, which is less code for one engine and a fork for each, or to
imitate Windows, whose interface is much larger and needs the programs' Windows code for files, threads and Direct3D
too.

## Consequences

- 604 lines to maintain, and X functions to add when a program needs more.
- Tempest is upstream's, without a change.
- The controller is not part of it. Linux programs read it from `/dev/input` or through SDL2.

**What would reverse this:** programs that need so much of X11 that a hook in each is less code, or an engine that takes
a platform from outside by itself; that one then does not need this.

---
id: decision-35
title: 'A program is built from ports/<program>, and a fork is for a large change'
date: '2026-12-30'
status: accepted
---

## Context

Every program we build had a fork with a branch of ours: OpenGothic, its engine Tempest and its archive library
ZenKit alone made three. A fork hides how small the change is, has to be rebased or merged at each update, and its
branches had different names. After the engine's part was gone (decision-36), what was left for OpenGothic was two
patches of 13 and 91 lines and four files that upstream never sees.

Other SDKs for consoles keep a directory for each package with a recipe and patches (devkitPro, VitaSDK), and so do
FreeBSD's ports.

## Decision

`ports/<program>/` has everything that is ours: the pinned commit of upstream, the patches, the console's own files and
the build script. `scripts/port-source.sh` fetches the sources and applies the patches. The form of the patches is the
registry's (doc-14).

What several programs share goes to `runtime/`, never to a program's directory.

A fork stays where the change is too large to read as patches or is developed with its own history: Mesa
(decision-13), SDL2, LibOrbisPkg and, until somebody moves them, RetroArch and sonic3air.

## Consequences

- An update of upstream is a new pin, and a patch that no longer applies stops the build. In a fork, the merge did it.
- To change a patch, one works in a checkout of upstream (`OPENGOTHIC_DIR` builds it as it is) and writes the
  difference back. A fork needs no such step. That is the price.
- The forks of OpenGothic, Tempest and ZenKit are not used by the build. They stay as they are.

**What would reverse this:** a program whose patches have to be changed at most updates of upstream, or grow past what
a person reads in one sitting. That program gets a fork.

---
id: decision-29
title: 'One repository serves two targets, chosen by ORBSDK_TARGET'
date: '2026-12-29 10:36'
status: accepted
---
## Context

orbsdk gains the PlayStation 5 as a second target (plan.md §9). On 2026-12-29 all 242 names that the
built runtime archives import from libkernel on PS4 were found exported by PS5's libkernel 13.60 under
the same NID, and the syscall numbers compared were equal. So most of the runtime is expected to be
shared source. What differs is known to be the image format, the process parameters, the import
database and the declarations.

## Decision

PS5 support lives in this repository. `ORBSDK_TARGET=orbis|prospero` selects the target, with `orbis`
as the default. Each target has its own sysroot, `bin/` and portlibs prefix, and a portlib's stamp
names its target. Both ship under one version (decision-10).

The alternative was a separate `orbsdk-ps5` repository. It would leave the PS4 build untouched, and it
would make every libc, libc++ and jemalloc fix a change to be carried across by hand.

## Consequences

Every script that names a path or a flag learns the target, and every shared change must be proven on
two consoles. The split itself is held to a stricter rule: the PS4 output stays byte-identical.

**What would reverse this:** most shared runtime files needing a platform condition. Then the sharing
is nominal, and two repositories would be cheaper.

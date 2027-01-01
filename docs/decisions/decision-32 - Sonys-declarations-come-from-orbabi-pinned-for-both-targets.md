---
id: decision-32
title: 'Sony''s declarations come from orbabi, pinned, for both targets'
date: '2026-12-29 10:36'
status: accepted
---
## Context

The PS4 sysroot still takes 28 headers of Sony's API from the OpenOrbis SDK, which is GPL-3.0
(ORB-79.2). orbabi now generates declarations for both consoles from orbdata's measurements, with the
evidence for each. At `14169e7` it does not cover everything orbsdk calls: of the 34 functions in
orbdata's `orbsdk.list` it declares 20 for PS4 and 9 for PS5.

## Decision

Sony's declarations come from orbabi, pinned by commit in `orbabi.lock`, for both targets.
The PS5 sysroot takes them from nowhere else from its first day, so no OpenOrbis header reaches it. The
PS4 sysroot moves over when orbabi declares what orbsdk calls. A missing declaration is added in
orbdata, never written here.

The alternative was the plan in ORB-84: this repository runs sigprobe and generates the declarations
itself. That would repeat what orbatlas already does.

## Consequences

Done for both consoles on 2027-01-01 (orb-79.2): no header of OpenOrbis is in the SDK.

orbsdk waits on orbdata for each declaration it lacks. The type names change, because orbabi does not
use OpenOrbis's names, so liborbis and the forks need edits. ORB-79.2 and ORB-84 follow this method.

**What would reverse this:** orbabi being unable to declare something the runtime needs, for a reason
that measuring cannot fix.

---
id: decision-10
title: 'One repository, one version, one artifact'
date: '2026-09-20 21:12'
status: accepted
---

## Context

The SDK is currently three repositories joined by eight environment variables, and versions between
them are coupled by comment and content hash because there is no package to version:
`mesa-ps4/release.yml` says it "must stay in step with `orbis-ports/RetroArch`'s orbis-toolchain
action"; `kit.yml` pins two literal SHAs in an env block; the Mesa build records an
`orbis-compat-include-sha256` and the bundle gate refuses on `pairing=MISMATCH`; a cache key string is
kept in sync by hand between two workflows, with the drift risk noted in a comment.

The three-way split was reasoned, not accidental: the overlay was expected to shrink toward upstream
while the kit grew, and things with different lifecycles deserve different repositories. That reasoning
was correct at the time.

Owning the libc ends the difference. Nothing shrinks toward OpenOrbis any more; it all grows together
and ships together.

## Decision

One repository, one version number, one artifact: a relocatable
`orbsdk-<version>-<host>.tar.zst` built by CI from pinned inputs.

`orbis-compat` and `orbis-porting-kit` merge in and are archived (ORB-22).

**Done.** ORB-22 completed 2026-09-21..22 (ORB-39..42) and both predecessors are archived (ORB-42.5).
`scripts/package-sdk.sh` writes `build/dist/orbsdk-<version>-<host>.tar.zst` (ORB-16); the CI half of
that is ORB-52 and is still open ([[decision-14]]).

## Consequences

- Content-hash pairing, `BUNDLE.txt` with `gate=`/`pairing=`, the two-mode setup action and the
  hand-synced cache keys all disappear, because a version number does their job.
- A consumer names one version. `setup@v2` takes one input.
- The overlay's surviving parts are re-homed: measurements to `abi/`, and the platform runtime — jit,
  boot, log, env, ime, data — to `liborbis`, linked by name rather than forced in with
  `--whole-archive`.
- Reproducibility becomes testable: two CI runs of the same inputs must produce byte-identical
  sysroots. The existing byte-comparison discipline from `verify-sdk-bundle.sh` carries over even
  though the script does not.
- Product forks stay separate repositories. They are products, not parts of the SDK.
- **What would reverse this**: a part of the SDK acquiring a genuinely independent lifecycle again — the
  condition that made the three-way split right in the first place. Owning the libc removed it, and
  nothing in the plan puts it back.

---
id: decision-14
title: Local first; CI arrives with the first release
date: '2026-09-20 21:28'
status: accepted
---

## Context

The plan leans on CI in several places: a build on every push, an ABI header compiled in every job, a
nightly ports matrix, byte-comparison of two builds, a console runner. All of that is right
eventually and premature now.

Nothing here has been built yet. Gate G1 has not run. The target triple is undecided. There is one
developer, on one machine, with a console on the same desk. Under those conditions a CI pipeline is
not a safety net — it is a second build system to keep working, configured against inputs that are
still changing, paid for on every push in attention rather than money.

The predecessor repositories show both sides of this. Their CI is genuinely good: negative controls
that corrupt a header and require a specific error message, mutation tests, exact exit codes. It is
also 1576 lines in one repository, with cache keys hand-synced across two others and pins carried as
literal SHAs in an env block — an amount of machinery that only pays back once the thing it builds is
stable enough to regress.

## Decision

Work local first. Build, test and iterate on the developer machine and the console on the desk.

Do not add GitHub Actions workflows until the first release needs them — that is, until there is an
artifact somebody other than the maintainer would download.

The repository is **private** until then.

## Consequences

- Checks that CI would run are written as scripts that run locally first. They are not lost work: a
  workflow later is a thin wrapper around a script that already exists and already passes. Keep the
  negative-control discipline from day one, because that discipline is about the check, not about
  where it runs.
- Acceptance criteria that say "in every CI job" mean "in the local build now, and in CI when CI
  exists". ORB-3 is the one affected today.
- ORB-16 is where this decision expires: shipping a versioned artifact with a setup action is exactly
  the point at which somebody else consumes the build and CI starts earning its keep.
- Reproducibility is still a requirement, it is just checked by hand until then: two builds of the
  same pinned inputs must produce the same sysroot.
- Private also means the licensing work is not urgent in the way it would be for a public repository.
  It is done anyway ([[decision-7]], ORB-4, ORB-5), because the point is to not repeat what the
  unlicensed upstreams did, and because the hazards are in the shipped binary rather than in the repo.
- Going public is a separate, deliberate act, and it belongs with ORB-24: an installer, a one-page
  README and something a stranger can actually run.

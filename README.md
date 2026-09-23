# orbsdk

A PlayStation 4 SDK: one repository, one version, one artifact.

The PS4 is a FreeBSD cross target to clang. This repository is the work of making that literally
true — an owned sysroot with FreeBSD headers, a C++ runtime built from LLVM source, a C library over
libkernel, generated import stubs, a clang config file that carries the target, and a port catalogue
that is somebody else's package manager with a four-line triplet.

It replaces an arrangement of three repositories joined by eight environment variables, in which the
ABI of a PS4 program was agreed by nobody and reconciled at the link line by interposition.

**Status: it builds, it installs, and things run on hardware.** Both gates are closed. Gate G1 built
libc++, libc++abi and libunwind from a pinned LLVM into the sysroot; gate G2 chose FreeBSD 11-stable's
`lib/libc` over libkernel's exports and closed on it (decision-22), so the C library, the C++ runtime,
the crt, the import stubs and the post-link tools are all orbsdk's own. The SDK is one reproducible
archive that installs with `install.sh` and needs one environment variable.

What runs on the console today: `tests/libc/hello`, the `tests/g1-smoke` program with two loadable
modules, `examples/`, OpenGothic, sonic3air, and RetroArch with a libretro core entering `retro_run`.

`plan.md` is the work and where it stands. The phases and the open front are there, not here.

## Where to start

| you want | read |
|---|---|
| Why any of this, and in what order | `plan.md` |
| A decision, its context and what would reverse it | `.backlog/decisions/` |
| The full argument this plan was extracted from | `docs/review-2026-09-20.md` |
| What the predecessor repositories actually contained | `docs/survey-2026-09-20.md` |
| Raw measured data behind the decisions | `abi/measure/` |
| How work is done here | `CLAUDE.md` |

Tasks are tracked with [Backlog.md](https://github.com/MrLesk/Backlog.md) under `.backlog/`. Task
state is deliberately local for now; decisions and documents are tracked in git. See decision-12.

## Licence

BSD-2-Clause, the same licence as the FreeBSD sources this SDK reassembles, so that code can move
between the two without a licence change. See `LICENSE`.

Forks and repackaging are explicitly welcome. A project maintained by one person should be one that
anyone can pick up.

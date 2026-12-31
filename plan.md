# orbsdk: the plan

What the SDK is for, what is settled, and what is left. Tasks have the detail (`bd list`), and `docs/decisions/` the
reasons. The plan up to 2026-12-31, with the diagnosis of the predecessor and the finished phases, is in the git history
at `8948411`.

## Goal

Boring and forkable. The PlayStation 4 and the PlayStation 5 are FreeBSD targets for clang. The SDK is one artifact that
anybody can rebuild from public inputs. If its maintainer disappears, a stranger can clone it and build exactly what the
maintainer had.

A program should need nothing that is particular to a console, or as little as its code has for any other platform. What it
does need is either in the SDK, for every program, or in `ports/<program>` (decision-35).

## Where it stands

| | PlayStation 4 | PlayStation 5 |
|---|---|---|
| C and C++ libraries, threads, signals, files, timers | works | works |
| loadable modules | works | not tried |
| SDL2: picture, sound, pad, keyboard | works | works |
| Vulkan and OpenGL ES through Mesa | works | works |
| OpenGothic | works | works |
| RetroArch and its cores | works | the menu; no cores yet |
| Sonic 3 A.I.R. | works, from its own branch | not built |
| declarations of Sony's API | OpenOrbis's headers, GPL-3.0 | orbabi |

Three choices cannot be reversed without rebuilding every library and program: the target `x86_64-unknown-freebsd11` with a
32-bit `wchar_t` (decision-15), FreeBSD's C library (decision-22), and modules that are shared objects (decision-24).

## What is left

In this order, unless a task says otherwise.

1. **Nothing from OpenOrbis** (orb-79, orb-79.2). The PlayStation 4's sysroot takes 28 headers and stb from it. orbabi declares
   most of what they do; the rest has to be measured there first. After this no GPL-3.0 file is in the SDK, and a stranger
   needs one download less.
2. **An SDK that a stranger can install** (orb-24, orb-52). The archive exists (`scripts/package-sdk.sh`). It needs a build
   that does not depend on one computer, and the decision to publish: there are no public releases until then.
3. **A larger catalogue of libraries** (orb-14, orb-23). decision-6 chose vcpkg before the recipes in `ports/` existed. orb-14
   either starts it or supersedes the decision.
4. **Corrections that become the C library's own work** (orb-19, orb-86): relative paths, `getcwd`, timers.
5. **One runtime for each process** (orb-80, orb-28). Every module carries its own C library today, so a RetroArch session has
   two allocators. An executable can already publish functions to a module (decision-23).
6. **Changes for upstream projects**, each only with the maintainer's consent: SDL (orb-29), RetroArch (orb-30), and what
   OpenGothic, Tempest and ZenKit could take (orb-og).

## Open questions

| | question | what it blocks |
|---|---|---|
| **M3** | Can a computer start a title on the PlayStation 4 by itself? | tests on hardware without a person (orb-10, orb-21) |
| **P3** | How does the PlayStation 5's loader place thread-local storage, and does it load a program's own modules? | modules on that console |
| **P4** | What may a title do with executable memory on the PlayStation 5? | emulators with a recompiler |

The answered ones: M1 (doc-7), M2 (doc-2), M4, M6 and M7 (doc-8), M5 (doc-3), M8 (doc-29), P1 (doc-29), P2 (doc-34),
P5 (doc-36).

## Considered and rejected

- **musl.** It costs the same work below as FreeBSD's library, and its design assumes that it owns the thread structure, which
  libkernel does here.
- **picolibc, newlib.** They are for systems without files, sockets and signals; this one has them.
- **llvm-libc.** Its threads need Linux's futexes. Look at it again about 2030 (orb-27).
- **Correcting OpenOrbis from outside**, by replacing its functions at the link: the cost grows with every program.

## Risks

- **One maintainer.** That is why everything is rebuilt from pinned public inputs.
- **A working jailbreak is an input that we do not control.** The test consoles stay on their firmware: 11.00 and 13.60.
- **Two consoles double the work of testing.** Shared code is tried on both before it reaches `main`.

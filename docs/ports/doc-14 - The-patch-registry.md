---
id: doc-14
title: The patch registry
type: guide
created_date: '2026-09-21 17:31'
updated_date: '2026-09-23 10:08'
---
ORB-46. `ports/patches/<family>/<project>/` holds patch series for software built on this platform, read
by `tools/orbis-patch.sh` and `cmake/orbsdk/patch.cmake`. It came from orbis-porting-kit at 88508eb;
this text was its README.

Every line in here is a line somebody has to carry at each update, so the registry exists to make that
cost **visible and finite** rather than to make it comfortable. A patch lives here instead of in a fork
of the project, and a fork lives on only when a patch genuinely cannot do the job.

    patches/<family>/<project>/NNNN-<slug>.patch
    patches/<family>/<project>/SERIES

A program that this repository builds itself keeps its series beside its other files, one for each upstream project:
`ports/<program>/patches/<project>/` (decision-35). `ref:` is then a commit, and `into:` says where in the program's
sources the project is. `tools/orbis-patch.sh` reads both places.

A family is just a directory: a plain engine, an SDL game or a submodule of a submodule goes beside
`libretro/` under a name that says where it came from.

## SERIES, and the one field that matters

`SERIES` names the upstream URL and the ref the patches were written against, then one entry per patch
with an `upstream-status:` of `local`, `sent <url>` or `merged <sha>`.

⚠ **That field is not bookkeeping.** `orbis-ports/dynarmic` carried a six-line change to `externals/mcl`
for two months after upstream had fixed the same defect in `01eeffcb` — by adding the specialisation
beside the original rather than replacing it. The automatic merge then kept both edits and produced the
specialisation **twice**, which does not compile. Nothing was wrong with the patch; there was simply
nowhere to record that it had been overtaken. Whoever marks one `merged` deletes it in the same commit.

## ⚠ A library patch is an asset; an application patch is a debt

The distinction decides what this directory is for. A patch on a **library** is amortised over every
consumer of that library: one SDL2 backend serves every game that links it, which is why devkitPro keeps
76 of them for the Switch and why its SDL2 port is a 26,628-line patch on 41 files rather than a fork. A
patch on an **application** serves one project and composes with nothing.

Almost every patch in `libretro/` is the second kind, and that is not a reason to delete the registry —
the alternative is not "no patches", it is forks and edited clones that the next `--update` throws away.
It is a reason to treat the registry as a **staging area that drains**, and to say out loud how each
line leaves.

`exit:` names that route, with `exit-why:` giving the file that decided it:

| route | meaning |
|---|---|
| `none` | kernel truth or a product decision. It stays, and saying so is also information |
| `upstream` | the software's own maintainers would take it |
| `portlib:<lib>` | a prebuilt dependency removes the need |
| `overlay:<shim>` | a shim in orbsdk (liborbis or libc-fixes; the overlay until ORB-39/40) removes the need |

`(candidate)` means the route is plausible and nobody has proved it.

⚠ **`(wired)` means the shim has landed and the patch now CALLS it**, which is a different state from
either end of the table and was missing from it until 2026-09-19. A wired patch is not deletable and it
is not kernel truth either: what is left of it is the arm that selects the shim — an `#ifdef`, an
`#include`, a call, and whatever the platform arm has to *stop* upstream from doing — and the only route
out of that is `upstream`. It is counted as having an exit because the debt it represents has already
been paid down. Do not read `(wired)` as "still waiting": read it as "the measurement that justified the
shim is now a call, and the residue is upstream's question".

`(part wired)` is the same with a boundary inside one patch: melondsds/0004's promote hunk calls the
shim, and the four fastmem hunks beside it are kernel truth that nothing in the overlay will ever answer.

`tools/orbis-patch.sh debt` prints the whole table and groups it, because the useful question is not
"how many patches are there" but "what would one deletion buy".

## The count, and what it bought

- **2026-09-19, the thirty patches this registry started with:** 16 had an exit and 14 were kernel
  truth — the same 14 the independent survey in
  `ps4-mesa-docs/docs/PLAN-minimal-port-diff-20260919.md` reached from the other direction. Reading
  those 14 again split them seven and seven, and the seven that were not kernel truth went back to
  RetroArch the same day (last section), leaving 23 here.
- **2026-09-23**, after ORB-60 added ten patches over nine cores the FreeBSD headers had broken:
  **34 patches; 27 have an exit, 7 are kernel truth or a product decision and stay.** By route: 14
  `upstream (candidate)`, 7 `overlay:orbis_jit (wired)`, 7 `none`, and one each of `portlib:zlib`,
  `portlib:lua (candidate)`, `overlay:sem_*`, `overlay:orbis_jit (part wired)`,
  `overlay:net/if_dl.h + tls_init` and `overlay:getcwd (candidate)`.

Two examples of why the field is worth the typing:

- `libretro/play/0001` touches exactly one file, `deps/Dependencies/build_cmake/zlib/CMakeLists.txt`. It
  is a **zlib patch wearing an application's name**, and it dies the day zlib arrives prebuilt.
- **Seven patches across five cores** were one absent executable-memory allocator, and an eighth in
  part. `orbis_jit` in the overlay is that allocator, and on **2026-09-19 all eight were wired to it** —
  so the interesting number is no longer eight patches but what the wiring removed: play/0005 lost ~130
  lines of arena and coalescing free list; swanstation/0003 and /0004, mupen64plus_next/0001 and
  melondsds/0004 lost four hand-written copies of the same 16 KiB rounding; and every one of them lost a
  hand-written `extern` for a file in RetroArch's own tree that shipped no header — which is also why
  none of them could have been built standalone on this console. What is left in each is an
  `#include <orbis_jit.h>` and a call. ⚠ **The shim's free list, block header and address search have
  never executed on hardware**; what was measured on 2026-09-19 is that six cores build against them.

## Three ways in, one registry

| consumer | how |
|---|---|
| a shell harness | `tools/orbis-patch.sh apply <family>/<project> <srcdir>` |
| CMake, sources fetched at configure time | `orbis_patch_source()` from `cmake/orbsdk/patch.cmake`, as a `FetchContent` `PATCH_COMMAND` or an `ExternalProject` step |
| a checked-out submodule | the same shell entry point, from the superproject |

⚠ **The CMake path is not a convenience.** `libretro/melondsds/0004` is the measured reason it exists:
melonDS-DS pulls its dependencies with `FetchContent`, so those trees do not exist until `cmake` has
run, and a harness that patches "after clone, before build" cannot reach them at all. Any project whose
sources arrive during configure has the same shape.

## What belongs here

A patch makes the software **build or behave** on this platform: a platform arm, a header this SDK spells
differently, an assumption about `dlopen` or about a 4 KiB page.

⚠ It is **not** the place to work around a bug in our own harness — inherited unchanged from the libretro
registry, because it was learned the expensive way: two early failures were the harness searching the
wrong directory for objects and a `grep -q` under `pipefail` killing `llvm-nm` with SIGPIPE, and
patching the software would have buried both.

Anything that is not this platform's problem goes upstream instead, and `upstream-status` is where that
is tracked. A clang-version workaround, a missing `NOT CMAKE_CROSSCOMPILING`, a lazy loader that any
platform would want — none of those are ours to keep.

## Generating one

From inside the checkout, `git format-patch` or `git diff > NNNN-slug.patch`. ⚠ A patch that touches a
**submodule** has to be generated from inside it with the superproject's prefixes, or it records
`-Subproject commit <sha>` and nothing else:

    git -C deps/<sub> diff --src-prefix=a/deps/<sub>/ --dst-prefix=b/deps/<sub>/

`git apply` from the checkout root then finds the file by path, which is all it needs. That exact
mistake once produced a patch containing no changes at all, which appeared to work only because the file
had been edited by hand and nothing ever put it back.

## What went back to RetroArch, and why

On 2026-09-19 seven patches over two cores left this registry for
`RetroArch/ps4/core-patches/<core>`, which is the frontend's own tree and is applied **after** this one
by `ps4/build-cores.sh`. Each was sent back by its own `exit-why`, written before anyone was looking for
a boundary:

| patch | its own exit-why |
|---|---|
| `mupen64plus_next/0002` | "renderer selection, a product decision" |
| `mupen64plus_next/0004` | "frame instrumentation across five files" |
| `mupen64plus_next/0005` | "processes RDP commands inline, a performance decision" |
| `mupen64plus_next/0006` | "GLideN64 reports what the depth attachment decided" |
| `mupen64plus_next/0007` | "refuses an option this GL cannot honour" |
| `mupen64plus_next/0008` | "takes the depth test desktop GL takes" |
| `melondsds/0001` | "which of the frontend objects this link may use" |

The test they fail is the one at the top of `ps4-mesa-docs/docs/PLAN-kit-boundary-20260919.md`: a
standalone build of the same core on this console, with no RetroArch anywhere, would not need one line
of them. The last three are reports about what mesa-ps4 does with a depth attachment, carried as a core
patch because a core is where it was noticed; they belong beside that driver's known issues and stay in
the frontend until it answers.

⚠ **The numbers in a file name are not renumbered when a patch changes trees.** `0002` and
`0004`..`0008` are missing from `mupen64plus_next/` here and `0001` from `melondsds/`, and those gaps are
the record. Renumbering would make a patch unfindable by the name every log, commit and document already
uses.

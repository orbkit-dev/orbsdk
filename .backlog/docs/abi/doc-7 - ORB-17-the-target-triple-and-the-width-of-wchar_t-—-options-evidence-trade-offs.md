---
id: doc-7
title: >-
  ORB-17: the target triple and the width of wchar_t — options, evidence,
  trade-offs
type: specification
created_date: '2026-09-21 09:53'
updated_date: '2026-09-23 10:08'
---
**Decided. This is the options comparison behind decision-15, not an open question.** `decision-15`
chose `x86_64-unknown-freebsd11` with a 32-bit `wchar_t` on 2026-09-21, conditional on gate G2;
`decision-22` closed G2 on the FreeBSD libc on 2026-09-22, which discharged the condition. Nothing
below is pending except the `-march=btver2` measurement in "Independent findings", which no decision
needs.

What it is kept for: the four triples' **measured driver behaviour** at clang 22.1.8, which is
recorded nowhere else, and the list of what would have to be re-measured if `x86_64-scei-ps4` were
ever reconsidered. Every fact was measured on 2026-09-21 with the pinned clang 22.1.8.

## Why the two questions are one, and irreversible

The triple sets the width of `wchar_t`, and that width is part of every struct and every function
signature containing one, in every static library. The triple also fixes the default `operator new`
alignment, whether constructors go into `.init_array` or `.ctors`, and which platform macros upstream
code sees — and upstream keys behaviour on those macros in ways this project does not control.

Both become irreversible the moment libraries built with them go into a binary cache that other
people's ports link against. That is why the decision was taken at the end of Phase 1, before a cache
exists: ORB-14 (the vcpkg triplet) and ORB-23 (the nightly cache) are the tasks that spend the
remaining slack, and after either of them a change is a migration rather than a rebuild.

## The options

| | triple | `__FreeBSD__` | `wchar_t` |
|---|---|---|---|
| **A** | `x86_64-pc-freebsd12-elf` | 12 | 32-bit `int` |
| **B** | `x86_64-unknown-freebsd11` | 11 | 32-bit `int` |
| **C** | `x86_64-scei-ps4` | 9 | **16-bit `unsigned short`** |
| **D** | `x86_64-unknown-freebsd9` | 9 | 32-bit `int` |

A was the status quo: every build in the organisation used it, including the OpenGothic results in
ORB-1. B was plan.md's proposal. C is clang's own PS4 target, the one Sony's SDK uses and the one
OpenOrbis built its `libc.a` with. D is the kernel's real generation and nobody argued for it; it is
listed so that it is ruled out explicitly rather than by omission.

## What the compiler actually does with each — measured

From `clang -dM` and `clang -###` at 22.1.8:

| | A freebsd12 | B freebsd11 | D freebsd9 | C scei-ps4 |
|---|---|---|---|---|
| `__BIGGEST_ALIGNMENT__` | 16 | 16 | 16 | **32** |
| default `operator new` alignment | 16 | 16 | 16 | **32** |
| `__ORBIS__`, `__SCE__` predefined | no | no | no | **yes** |
| constructors emitted into | `.init_array` | `.init_array` | `.init_array` | **`.ctors`** (`-fno-use-init-array`) |
| `-fuse-ld=lld` | accepted | accepted | accepted | **error: unsupported option** |
| linker invoked | `ld.lld` | `ld.lld` | `ld.lld` | **`orbis-ld`, with `--lto=full`** |
| system headers searched in | `--sysroot/usr/include` | same | same | **`<clang>/../../target/include`, `target/include_common`** |
| default `-mcpu` | generic x86-64 | generic | generic | **`btver2`** (Jaguar — the PS4's CPU) |
| stack protector by default | off | off | off | **strong** |
| `-ffunction-sections -fdata-sections` | off | off | off | **on** |

The review had asserted the first six rows of C without measuring them; measurement confirmed that
the PS4 driver refuses `-fuse-ld`, execs `orbis-ld`, and expects Sony's `target/include` layout, and
added the rest: 32-byte `operator new` alignment, `.ctors`, full LTO at link, a strong stack protector
and Jaguar codegen.

## The evidence that decided it

- **M1 (doc-2):** all 84 Sony struct layouts that compile are byte-identical under C and B. C's
  32-byte `__BIGGEST_ALIGNMENT__` moves none of them. **Sony's API does not care which triple we pick.**
- **M2 (doc-2):** the whole sce surface touching `wchar_t` is one header, five pointers and one field
  inside a struct M1 proved identical. **`char16_t` in our own sce headers is sufficient**; nothing
  Sony-facing needs a 16-bit `wchar_t`.
- **M5 (doc-3):** under `-nostdlib`, which every link here uses, the FreeBSD driver's crt and library
  choices are moot. It contributes `--eh-frame-hdr` and nothing that fights us.
- **The libc++ locale backend is not a differentiator.** libc++ selects it on `defined(__FreeBSD__)`
  without reading the version, and all four options define it. (xlocale.h.)
- **Upstream keys on `__FreeBSD_version`, not `__FreeBSD__`.** Across mesa-ps4, RetroArch, SDL2,
  OpenGothic, ZenKit, Tempest, sonic3air, beetle-psx, Panda3DS, dynarmic and fmt there is no
  comparison against `__FreeBSD__`'s value at all; every version check reads `__FreeBSD_version` from
  `sys/param.h` — from the header set (decision-3), not from the triple. So A, B and D differ, for
  these ports, only in one integer nothing reads.
- **Upstream does key on `__SCE__`.** SDL2's `SDL_audiocvt.c:54` changes its SIMD path under it;
  RetroArch's `libretro-common/hash/lrc_hash.c:82-90` avoids `<shaintrin.h>`. Both assume Sony's
  compiler and Sony's headers, so activating them against this sysroot would be wrong.

## Option by option

**A — `x86_64-pc-freebsd12-elf`.** Costs nothing to keep, and claims FreeBSD 12 — the release that
changed `struct stat` and `struct dirent` to 64-bit inodes (ino64), while this kernel is FreeBSD 9 and
decision-3 pins headers to 11.4 specifically to stay before ino64. `__FreeBSD__ 12` beside an 11.4
`sys/param.h` is a self-contradicting target: harmless while nothing reads the value, and the kind of
harmless that becomes a silent ABI error the day a port writes `#if __FreeBSD__ >= 12`. Its `-elf`
environment suffix is non-standard for FreeBSD and was carried from the predecessor without a recorded
reason.

**B — `x86_64-unknown-freebsd11` (chosen).** Consistent with decision-3 (compiler and headers both say
11, both before ino64) and with decision-4's C.1 (FreeBSD's libc is written for 32-bit `wchar_t`, and
its UTF-8 locale code relies on `wchar_t` holding any code point). 32-bit `wchar_t` is what every Unix
program assumes, so `std::wstring` over non-BMP text, `wcstombs`, `std::regex` over `wchar_t` and
`codecvt<wchar_t>` behave as upstream expects. The driver is boring: `ld.lld`, `--sysroot`,
`.init_array`, nothing Sony-specific. It keeps the width everything was already built with. Against
it: no Jaguar codegen unless the config file passes `-march=btver2`, and upstream `__SCE__` paths are
not taken — correct for the two known cases, but an upstream PS4 port written against Sony's SDK will
not recognise this target without `__ORBIS__` checks.

**C — `x86_64-scei-ps4`.** For it: it matched what OpenOrbis built `libc.a` with, so the `wchar_t`
split would have disappeared immediately; `__ORBIS__` and `__SCE__` predefined; Jaguar codegen; the
target a Sony developer would recognise. Against it, and these are the traps:

- **16-bit `wchar_t` is Windows' ABI, not Unix's.** Every port that treats `wchar_t` as a code point
  breaks the way it breaks on Windows: silently, on non-BMP text.
- **It fights decision-4.** FreeBSD's libc is built for 32-bit `wchar_t`. C is coherent only with
  option C.2, Sony's 16-bit `libSceLibcInternal`, so choosing C would have pre-empted gate G2.
- **The driver is not built for us.** It refuses `-fuse-ld`, runs `orbis-ld`, wants `target/include`
  beside the compiler, and forces full LTO. Each needs a wrapper or a fake layout to impersonate
  Sony's SDK, and Sony maintains those behaviours for Sony's toolchain.
- **`.ctors`, not `.init_array`.** Both of the linker script's defects so far (`.tdata.*` and
  `.init_array.*`; doc-1, ORB-4) were bare-name rules. C adds a third section family to get right, and
  objects built under C and under anything else would put constructors in two places.
- **32-byte `operator new` alignment.** Code built under C assumes `new` returns 32-byte-aligned
  memory; a C++ runtime built for a 16-byte target would disagree.
- **`__SCE__` paths activate** against headers that are not Sony's, and the **stack protector is on by
  default**, needing `__stack_chk_guard` and `__stack_chk_fail` from the C library.
- Everything built so far would be rebuilt at a different `wchar_t` width, including the Mesa narrow
  build and every OpenGothic result in ORB-1.

**D — `x86_64-unknown-freebsd9`.** The only triple that tells the truth about the kernel's generation,
and it contradicts decision-3 the other way: `__FreeBSD__ 9` beside 11.4 headers and a libc that
assumes a compiler saying 11. It gains nothing B does not, since nothing reads the value, and the
kernel's generation is already recorded where it matters, in `abi/orbis_abi.h`. **Ruled out.**

## The structural point

The width of `wchar_t` is fixed by the C library, not chosen beside it:

- **C.1, FreeBSD's libc** (decision-4, and what G2 settled on) → 32-bit → **A or B**.
- **C.2, Sony's `libSceLibcInternal`** (the fallback G2 declined) → 16-bit → **C**.

So ORB-17 was never independent of G2: choosing C would have chosen C.2 through the back door, before
the evidence G2 existed to collect. decision-22 closed G2 on C.1, which is why B is now unconditional.

## Independent findings — true whichever option was chosen

- **Nothing is compiled for the PS4's CPU.** It is AMD Jaguar (`btver2`: SSE4.2, AVX, F16C, BMI1,
  MOVBE); only the PS4 triple defaults to it, and nothing in the tree passes `-march` (still true at
  2026-09-23). Adding `-march=btver2` to the config file changes no ABI but does change codegen, so it
  is a separate decision to be benchmarked on OpenGothic before and after, not assumed to help.
- **`-ffunction-sections -fdata-sections`** are on by default under C only. Useful for size with
  `--gc-sections`, and what exposed the `.tdata.*` linker-script defect in Mesa. A config-file
  decision, not a triple one.

## What choosing B cost, and what is still unmeasured about C

The change was one string, `x86_64-pc-freebsd12-elf` to `x86_64-unknown-freebsd11`, in
`scripts/build-runtimes.sh`, `tests/*/build.sh` and the wrapper and cross files, plus a rebuild of the
runtimes, Mesa and one port and a hardware re-run of the G1 smoke test and OpenGothic. The predecessor
repositories kept A until they merged in; ORB-22 is done and both are archived, so there is one triple
in the organisation. The transitional cost B carried — the SDK's 16-bit `libc.a` inside a 32-bit
world, `orbis_wchar32.c`, the `libc16_*.o` objects and `check-wchar-link.sh` — was paid off by ORB-58,
which deleted all of it when FreeBSD's libc landed.

Two things about C were never measured, and each would be blocking if it were ever reconsidered:
whether the C library's `malloc` returns 32-byte-aligned memory (C's `operator new` assumes it), and
the maximum TLS alignment the loader accepts (C declares `MaxTLSAlign 256`; the FreeBSD triples do not
constrain it). The third, C's stack protector, is answered: **libkernel exports `__stack_chk_fail`
(NID `Ou3iL1abvng`) and `__stack_chk_guard` (an object, 64 bytes)**, which is why the libc leaves
`lib/libc/secure/stack_protector.c` out of its build (`runtime/libc/sources.txt`) — measured
2026-09-23 against `nids/libkernel.yaml` and the sysroot's `libkernel.so` stub.

The bar for reopening is in decision-22: not an inconvenience, but a defect in FreeBSD 11's libc that
this kernel cannot be made to satisfy at all.

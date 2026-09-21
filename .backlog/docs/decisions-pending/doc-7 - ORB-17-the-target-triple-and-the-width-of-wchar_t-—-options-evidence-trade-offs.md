---
id: doc-7
title: >-
  ORB-17: the target triple and the width of wchar_t — options, evidence,
  trade-offs
type: specification
created_date: '2026-09-21 09:53'
---

Decision material for ORB-17, not a decision. Every fact below was measured on 2026-09-21 with the
pinned clang 22.1.8 unless it says otherwise; the ones that were previously assumed are marked as
now verified.

## What is being decided, and why it cannot be undone

Two things that look separate and are not:

1. **The target triple** clang compiles for.
2. **The width of `wchar_t`**, which the triple sets.

Both become irreversible the moment libraries built with them go into a binary cache that ports link
against. `wchar_t`'s width is part of every struct and every function signature that contains one, in
every static library. The triple also fixes the default `operator new` alignment, whether constructors
go into `.init_array` or `.ctors`, and which platform macros upstream code sees — and upstream code
keys behaviour on those macros in ways this project does not control.

The decision is scheduled for the end of Phase 1, before a binary cache exists, which is the last
point at which changing it costs a rebuild rather than a migration.

## The options

| | triple | `__FreeBSD__` | `wchar_t` |
|---|---|---|---|
| **A** | `x86_64-pc-freebsd12-elf` | 12 | 32-bit `int` |
| **B** | `x86_64-unknown-freebsd11` | 11 | 32-bit `int` |
| **C** | `x86_64-scei-ps4` | 9 | **16-bit `unsigned short`** |
| **D** | `x86_64-unknown-freebsd9` | 9 | 32-bit `int` |

A is what every build in the organisation uses today. B is what plan.md proposed. C is clang's own PS4
target, the one Sony's SDK uses and the one OpenOrbis built its libc.a with. D is listed because it is
the kernel's real generation and nobody has argued for it — it should be ruled out explicitly rather
than by omission.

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

**Verified today, previously only asserted by the review:** the PS4 driver really does refuse
`-fuse-ld`, really does exec `orbis-ld`, and really does expect Sony's `target/include` layout.

**New, not in the review or the plan:** C also defaults to 32-byte `operator new` alignment, `.ctors`
instead of `.init_array`, full LTO at link, a strong stack protector, and Jaguar codegen.

## Evidence already collected

- **M1 (doc-2):** all 84 Sony struct layouts that compile are byte-identical under C and B. The
  32-byte `__BIGGEST_ALIGNMENT__` in C does not move any of them. **Sony's API does not care which
  triple we pick.**
- **M2 (doc-2):** the entire sce surface touching `wchar_t` is one header, five pointers and one field
  inside a struct M1 proved identical. **`char16_t` in our own sce headers is sufficient**; nothing
  Sony-facing requires a 16-bit `wchar_t`.
- **M5 (doc-3):** under `-nostdlib`, which every link here uses, the FreeBSD driver's choices of crt
  and libraries are moot. It contributes `--eh-frame-hdr`, and nothing that fights us.
- **The libc++ locale backend is not a differentiator.** libc++ selects it on `defined(__FreeBSD__)`
  without reading the version, and all four options define it. (xlocale.h.)
- **Upstream code keys on `__FreeBSD_version`, not `__FreeBSD__`.** Across mesa-ps4, RetroArch, SDL2,
  OpenGothic, ZenKit, Tempest, sonic3air, beetle-psx, Panda3DS, dynarmic and fmt, there is no
  comparison against the value of `__FreeBSD__` at all; every version check reads
  `__FreeBSD_version`, which comes from `sys/param.h` — from the header set (decision-3), not from the
  triple. So A, B and D differ, for these ports, only in one integer nothing reads.
- **Upstream code does key on `__SCE__`.** SDL2's `SDL_audiocvt.c:54` changes its SIMD path under
  `__SCE__`; RetroArch's `libretro-common/hash/lrc_hash.c:82-90` avoids `<shaintrin.h>` under it. Both
  assume Sony's compiler and Sony's headers. Under C both activate; under A, B, D neither does.

## The option by option

### A — `x86_64-pc-freebsd12-elf` (status quo)

**For:** it is what everything builds with today, so choosing it costs nothing now. Every port, the
Mesa fork, the overlay, and the OpenGothic results in ORB-1 are on it.

**Against:**
- It claims FreeBSD 12. FreeBSD 12 is the release that changed `struct stat` and `struct dirent` to
  64-bit inodes (ino64). This kernel is FreeBSD 9, and decision-3 pins headers to 11.4 specifically to
  stay before ino64. A predefined `__FreeBSD__ 12` beside an 11.4 `sys/param.h` is a self-contradicting
  target. Nothing in the organisation reads `__FreeBSD__`'s value today, so it is harmless today; it is
  the kind of harmless that becomes a silent ABI error the day a port does `#if __FreeBSD__ >= 12`.
- The `-elf` environment suffix is non-standard for FreeBSD and is carried from the predecessor
  without a recorded reason.

### B — `x86_64-unknown-freebsd11` (the plan's proposal)

**For:**
- Consistent with decision-3: compiler and headers both say 11, and both are before ino64.
- Consistent with decision-4 (C.1): FreeBSD's libc is written for 32-bit `wchar_t`, and its UTF-8
  locale code relies on `wchar_t` holding any code point.
- 32-bit `wchar_t` is what every Unix program assumes — Linux, FreeBSD, macOS. `std::wstring` holding
  code points above U+FFFF, `wcstombs` on non-BMP text, `std::regex` over `wchar_t`, and
  `codecvt<wchar_t>` all work as upstream expects.
- The driver is boring: `ld.lld`, `--sysroot`, `.init_array`, and nothing Sony-specific.
- Keeps today's `wchar_t` width, so nothing built so far has to change width.

**Against:**
- Loses Jaguar codegen unless the config file passes `-march=btver2`. (See "independent findings"
  below — this is true of A today too.)
- Upstream code with Sony-specific paths keyed on `__SCE__` is not taken. For the two known cases that
  is correct — both assume Sony's own toolchain — but it means any upstream PS4 port written against
  Sony's SDK will not recognise this target without adding `__ORBIS__` checks.
- Until the C library is ours, the SDK's libc.a stays 16-bit inside while everything around it is
  32-bit, so `orbis_wchar32.c` and the `libc16_*.o` objects stay necessary. This is true of A as well;
  B does not make it worse, and Phase 2 removes it.

### C — `x86_64-scei-ps4` (clang's own PS4 target)

**For:**
- Matches what OpenOrbis built libc.a with, so the `wchar_t` split disappears **immediately** — no
  `orbis_wchar32.c`, no `libc16` objects — for as long as that libc.a is used.
- `__ORBIS__` and `__SCE__` predefined, which is what Sony-SDK-aware upstream code expects.
- Jaguar codegen by default, and Sony's own choices for everything else.
- The target a Sony developer would recognise.

**Against:**
- **16-bit `wchar_t` is Windows' ABI, not Unix's.** Every port that treats `wchar_t` as a code point
  breaks the way it breaks on Windows, silently, on non-BMP text.
- **It fights decision-4.** FreeBSD's libc is built for 32-bit `wchar_t`. C is coherent only with
  option C.2 — Sony's `libSceLibcInternal` as the C library, which is itself 16-bit. Choosing C now
  pre-empts gate G2.
- **The driver is not built for us.** It refuses `-fuse-ld`, runs `orbis-ld` instead of `ld.lld`,
  wants `target/include` beside the compiler, and forces full LTO at link. Every one of those would
  need a wrapper or a fake layout to impersonate Sony's SDK, and those behaviours are maintained
  upstream by Sony for Sony's toolchain — they can change for reasons that have nothing to do with us.
- **`.ctors`, not `.init_array`.** Today's two linker-script defects (`.tdata.*` and `.init_array.*`,
  doc-1 and ORB-4) were both bare-name rules. C would add a third section family to get right, and
  mixing objects built with C and with anything else would put constructors in two different places.
- **32-byte `operator new` alignment.** Code compiled under C assumes `new` returns 32-byte-aligned
  memory. Whether the C library's `malloc` actually does is unmeasured, and a C++ runtime built for a
  16-byte target would disagree with code compiled for a 32-byte one.
- **Upstream `__SCE__` paths activate** — for the two known cases, paths written for Sony's headers,
  which this sysroot is not.
- **Stack protector on by default** needs `__stack_chk_guard` and `__stack_chk_fail` from the C
  library. Unverified whether the current one provides them.
- Changing now means rebuilding everything built so far at a different `wchar_t` width, including the
  Mesa narrow build and every OpenGothic result recorded in ORB-1.

### D — `x86_64-unknown-freebsd9`

**For:** the only triple that tells the truth about the kernel's generation.

**Against:** contradicts decision-3 the other way — `__FreeBSD__ 9` beside an 11.4 `sys/param.h`.
FreeBSD 11.4's headers and libc assume a compiler that says 11. It gains nothing B does not, since
nothing reads `__FreeBSD__`'s value, and the kernel's generation is already recorded where it matters,
in `abi/orbis_abi.h`. **Ruled out.**

## The structural point

The width of `wchar_t` is not a free choice. It is fixed by the C library:

- **C.1, FreeBSD's libc** (decision-4, the current plan) → 32-bit → **A or B**.
- **C.2, Sony's `libSceLibcInternal`** (the fallback at G2) → 16-bit → **C**.

So ORB-17 is not independent of gate G2. Choosing C now would be choosing C.2 now, through the back
door, before the evidence G2 is meant to collect. Choosing A or B is consistent with the current plan
and is re-openable only in the one circumstance where G2 falls back to C.2.

## Independent findings — true whichever option is chosen

- **Every build in the organisation is compiled for baseline x86-64.** The PS4's CPU is AMD Jaguar
  (`btver2`: SSE4.2, AVX, F16C, BMI1, MOVBE). Only the PS4 triple defaults to it; nothing in the kit
  passes `-march`. Adding `-march=btver2` to the config file is available under A, B and D and is a
  separate, measurable decision — it changes no ABI, but it does change codegen, so it should be
  benchmarked on OpenGothic before and after rather than assumed to help.
- **`-ffunction-sections -fdata-sections`** by default under C. Useful for size with `--gc-sections`;
  also what exposed the `.tdata.*` linker-script defect in Mesa. A config-file decision, not a triple
  one.

## Open — not measured, and would matter for C

1. Does the C library's `malloc` return 32-byte-aligned memory? Decides whether C's `operator new`
   alignment is safe with today's libc.
2. What is the maximum TLS alignment the loader accepts? C declares `MaxTLSAlign 256`; the FreeBSD
   triples do not constrain it.
3. Does the current libc.a provide `__stack_chk_guard` and `__stack_chk_fail`?

None of these needs answering if C is not chosen. All three need answering before it can be.

## Recommendation

**B, `x86_64-unknown-freebsd11`, with 32-bit `wchar_t`.**

It is the only option consistent with both decisions it depends on — decision-3's header pin and
decision-4's C library — and M1, M2 and M5 removed every Sony-facing reason to prefer C. It changes one
integer relative to A, and nothing measured reads that integer. It keeps the driver boring. It keeps
the `wchar_t` width everything has been built with so far.

**What would reverse it:** gate G2 falling back to option C.2, Sony's libc. At that point `wchar_t`
must be 16-bit and C becomes the coherent target, and the open questions above become blocking. That
is the one circumstance in which this should be reopened, and it is why this choice should be recorded
as conditional on G2 rather than as final.

**What choosing B requires, concretely:** the triple string changes from `x86_64-pc-freebsd12-elf` to
`x86_64-unknown-freebsd11` in `scripts/build-runtimes.sh`, `tests/*/build.sh`, and the wrapper and cross
files; runtimes, Mesa and one port rebuilt; the G1 smoke test and OpenGothic re-run on hardware. It
does not require touching the predecessor repositories, which keep A until they merge in (ORB-22).

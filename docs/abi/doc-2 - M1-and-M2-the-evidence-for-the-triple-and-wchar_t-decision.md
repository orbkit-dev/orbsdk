---
id: doc-2
title: 'M1 and M2: the evidence for the triple and wchar_t decision'
type: specification
created_date: '2026-09-20 21:53'
updated_date: '2026-09-23 09:52'
---
Evidence for ORB-17, the first irreversible decision (options paper doc-7, chosen in decision-15).
Neither measurement is a decision by itself. Measured 2026-09-20 with the pinned clang 22.1.8 against
the OpenOrbis SDK headers; **both re-measured 2026-09-23 and unchanged.**

## The answers

- **M1: the sce record layouts agree under both triples.** 84 Sony records, byte for byte identical
  under `x86_64-scei-ps4` and `x86_64-unknown-freebsd11`.
- **M2: `char16_t` is sufficient.** Nothing in the sce API needs the compiler's `wchar_t` to be 16
  bits. What it needs is UTF-16 *contents* in the IME buffers.

Together they remove the ABI objection to the FreeBSD triple.

## M1 (ORB-6): how, and the counts

A script that is now only in the history (`abi/measure/triple-layouts.sh`, removed on 2026-12-31). Every sce header in one translation unit, the unit compiled twice,
clang's own `-fdump-record-layouts-complete` output diffed. Nothing inspected by eye, nothing sampled.

    headers 149 compared, 14 skipped
    records 84
    ok      x86_64-scei-ps4 and x86_64-unknown-freebsd11 agree on every sce record layout

Of the four ways the triples differ — `wchar_t` width, `__FreeBSD__` version, the bit-field alignment
rule, `NewAlign` — only the last two can move a struct, and neither does: sce structs with bit-fields
are rare and none of the 84 is affected.

The script keeps only Sony's records. The unfiltered dump also differs in seven lines inside the C
library's own headers (`max_align_t`, `struct _IO_FILE`, which musl gated on `__FreeBSD__`) — not sce
ABI, and the sysroot has since replaced those headers outright (decision-3).

### The 14 headers not compared

These do not compile even with a preamble supplying `<stdint.h>`, `<stddef.h>`, `<sys/types.h>` and
`<wchar.h>`, so their records are not among the 84:

    AppInstUtil.h  Font.h  FontFt.h  Http.h  JpegEnc.h  Keyboard.h  libc.h
    LibcInternal.h  libmonovm.h  NpManager.h  NpTrophy.h  Pigletv2VSH.h  SysCore.h  Usbd.h

⚠ A header excluded from a comparison is a struct not compared. The risk is small — nothing in the
list is plausibly bit-field-heavy, and the 84 cover the graphics, audio, video out, pad, system and
kernel surfaces this project calls — but it is not zero. `Keyboard.h` is worth doing first, because it
is adjacent to the IME structs in M2.

## M2 (ORB-7): Sony's wide characters are five pointers and one field

Every `wchar_t` in the SDK's `include/orbis` classified by hand after `grep -rn`. **The entire sce
surface touching `wchar_t` is one header**, `orbis/_types/ime_dialog.h`, with six occurrences:

| where | kind |
|---|---|
| `OrbisTextFilter` typedef, 2 parameters | function parameter |
| `inputTextBuffer` in two dialog param structs | pointer field |
| `placeholder`, `title` | pointer field |
| `OrbisImeKeycode::character` | **value field** |

Five of the six are pointers or parameters and cannot move a struct — a pointer is eight bytes whatever
it points at. The one value field, `character`, sits in a struct that is one of the 84 M1 compared: its
layout is identical under both triples, because the surrounding `uint16_t keycode` and `uint32_t
status` absorb the difference.

Landed since: ORB-48 declares that surface `char16_t` in `sysroot/headers/orbis/_types/ime_dialog.h`
(`#define wchar_t char16_t` around the SDK's header), and `abi/orbis_abi.h` asserts the resulting
`OrbisImeKeycode` layout — 2, 4, 8, 12, 16, 24 in 32 bytes.

## The predefined macros, for the record

    x86_64-scei-ps4            __FreeBSD__ 9   __ORBIS__ 1   wchar_t unsigned short, 16 bits
    x86_64-pc-freebsd12-elf    __FreeBSD__ 12                wchar_t int, 32 bits
    x86_64-unknown-freebsd11   __FreeBSD__ 11                wchar_t int, 32 bits

⚠ Only `x86_64-scei-ps4` predefines `__ORBIS__`, which is why the config file defines it explicitly
(decision-5).

## What M1 and M2 did not settle, and how those closed

1. The clang PS4 driver hard-errors on `-fuse-ld`, execs `orbis-ld`, and expects `SCE_ORBIS_SDK_DIR`
   with `target/{include,lib}`; the FreeBSD driver does none of that. Measured as M5 in ORB-8 —
   doc-3.
2. A FreeBSD triple makes libc++ select its FreeBSD locale backend, which wants an xlocale API musl
   did not have (doc-1). **Closed by ORB-58**: the sysroot ships FreeBSD 11's full `xlocale/` family
   and libc++ is configured `LIBCXX_HAS_MUSL_LIBC=OFF`, so there is no locale fork to pay for.

---
id: doc-2
title: 'M1 and M2: the evidence for the triple and wchar_t decision'
type: specification
created_date: '2026-09-20 21:53'
---

Measured 2026-09-20 with the pinned clang 22.1.8 against OpenOrbis SDK headers. Both measurements
feed ORB-17, the first irreversible decision. Neither is a decision by itself.

## M1 (ORB-6): the sce record layouts agree under both triples

Method: `abi/measure/triple-layouts.sh`. Every sce header is included in one translation unit, the
whole unit is compiled twice, and clang's own `-fdump-record-layouts-complete` output is diffed.
Nothing is inspected by eye and nothing is sampled.

    headers 149 compared, 14 skipped
    records 84
    ok      x86_64-scei-ps4 and x86_64-unknown-freebsd11 agree on every sce record layout

**Result: they agree.** 84 Sony record layouts, byte for byte identical under both triples.

The candidate differences that could have moved a layout — the bit-field alignment rule and
`NewAlign` — do not, because sce structs with bit-fields are rare and none of the 84 is affected.

### What differs, and why it is not this question

The unfiltered dump does differ in seven lines, all inside the C library's own headers: `max_align_t`
and `struct _IO_FILE` in `bits/alltypes.h`, which musl gates on the `__FreeBSD__` version. The
script filters those out deliberately. They are not sce ABI, the sysroot replaces those headers
anyway (decision-3), and including them would answer a different question and answer it wrongly.

### The 14 headers not compared

These do not compile even with a preamble supplying `<stdint.h>`, `<stddef.h>`, `<sys/types.h>` and
`<wchar.h>`, so their records are not in the 84:

    AppInstUtil.h  Font.h  FontFt.h  Http.h  JpegEnc.h  Keyboard.h  libc.h
    LibcInternal.h  libmonovm.h  NpManager.h  NpTrophy.h  Pigletv2VSH.h  SysCore.h  Usbd.h

⚠ A header excluded from a comparison is a struct not compared. The risk is small — nothing in the
list is plausibly bit-field-heavy, and the 84 that were compared cover the graphics, audio, video
out, pad, system and kernel surfaces this project actually calls — but it is not zero, and it should
shrink rather than be forgotten. `Keyboard.h` is the one worth doing first, because it is adjacent
to the IME structs in M2.

## M2 (ORB-7): Sony's wide characters are five pointers and one field

Method: every `wchar_t` in `include/orbis` classified by hand after `grep -rn`.

**The entire sce surface touching `wchar_t` is one header**, `orbis/_types/ime_dialog.h`, with six
occurrences:

| where | kind |
|---|---|
| `OrbisTextFilter` typedef, 2 parameters | function parameter |
| `inputTextBuffer` in two dialog param structs | pointer field |
| `placeholder`, `title` | pointer field |
| `OrbisImeKeycode::character` | **value field** |

Five of the six are pointers or parameters, which do not change a struct's layout — a pointer is
eight bytes whatever it points at. Exactly one is a value field inside a struct, `character` in
`OrbisImeKeycode`, and that struct is one of the 84 M1 compared: its layout is identical under both
triples, because the surrounding `uint16_t keycode` and `uint32_t status` absorb the difference.

**Result: `char16_t` is sufficient.** Nothing in the sce API requires the compiler's `wchar_t` to be
16 bits. What it requires is that the *contents* of the buffers handed to the IME are UTF-16, which
is a matter of declaring those five pointers as `char16_t*` in our own sce headers rather than of
choosing an ABI for the whole toolchain.

This is the answer the decision hoped for, and it is now measured rather than hoped.

## The predefined macros, for the record

    x86_64-scei-ps4            __FreeBSD__ 9   __ORBIS__ 1   wchar_t unsigned short, 16 bits
    x86_64-pc-freebsd12-elf    __FreeBSD__ 12                wchar_t int, 32 bits
    x86_64-unknown-freebsd11   __FreeBSD__ 11                wchar_t int, 32 bits

Note that `x86_64-scei-ps4` predefines `__ORBIS__` and the FreeBSD triples do not, which is why the
config file defines it explicitly (decision-5).

## What this does not settle

M1 and M2 remove the *ABI* objection to the FreeBSD triple. They say nothing about the two
remaining practical questions, both of which belong to ORB-17:

1. The clang PS4 driver hard-errors on `-fuse-ld`, execs `orbis-ld`, and expects `SCE_ORBIS_SDK_DIR`
   with `target/{include,lib}`. The FreeBSD driver does none of that. ORB-8 is the measurement.
2. Choosing a FreeBSD triple means libc++ selects its FreeBSD locale backend, which wants an xlocale
   API this musl does not have. That is live today and written up in doc-1. It is a consequence of
   the choice, not an argument against it, but it has to be paid for either way.

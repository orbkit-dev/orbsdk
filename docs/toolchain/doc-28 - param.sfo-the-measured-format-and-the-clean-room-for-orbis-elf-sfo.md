---
id: doc-28
title: 'param.sfo: the measured format, and the clean room for orbis-elf sfo'
type: specification
created_date: '2026-09-24 15:15'
updated_date: '2026-09-24 15:23'
tags:
  - clean-room
---
ORB-79.3.1 replaces the two `param.sfo` operations `tools/make-pkg.sh` runs through `PkgTool.Core` —
`sfo_new` and `sfo_setentry` — with an `orbis-elf` subcommand. `PkgTool.Core` is LibOrbisPkg, LGPL-3.0,
so the replacement is written in a clean room (CLAUDE.md). This document is both halves of that, the way
doc-22 was for ORB-26: **the fact sheet** the writer is handed, and **the provenance** — what it was
given and what it was refused.

Everything below was measured on 2026-09-24 by **running** `PkgTool.Core` on inputs this repository
chose and reading the bytes it wrote. No tool source was read and no string was pulled out of its
binaries. The commands are `tests/orbis-elf/sfo/generate-reference.sh`, and its 24 outputs are the
fixtures under `tests/orbis-elf/sfo/ref/`.

⚠ **The fixtures are frozen.** ORB-79.3.2 removes `PkgTool.Core`, after which the generator has nothing
to run. The test compares against the committed files and never needs the tool.

## 1. The contract: what `make-pkg.sh` writes today

Ten entries, every package, in this order (the order does not matter — section 3):

| key | type | maxsize | value |
|---|---|---|---|
| `APP_TYPE` | Integer | 4 | `1` |
| `APP_VER` | Utf8 | 8 | the version, default `01.00` |
| `ATTRIBUTE` | Integer | 4 | `0x20`, the console chooses the enter button of the system's dialogs; `0` until 2026-12-30, doc-37 |
| `CATEGORY` | Utf8 | 4 | `gd` |
| `CONTENT_ID` | Utf8 | 48 | `IV0000-<TITLE_ID>_00-<16-char label>`, 36 bytes |
| `DOWNLOAD_DATA_SIZE` | Integer | 4 | `0` |
| `SYSTEM_VER` | Integer | 4 | `0` |
| `TITLE` | Utf8 | 128 | the title, any UTF-8 |
| `TITLE_ID` | Utf8 | 12 | `AAAA00000`, 9 bytes |
| `VERSION` | Utf8 | 8 | same as `APP_VER` |

⚠ `TITLE` is the only value a user controls freely, and it may contain spaces, punctuation and
multi-byte UTF-8 — `c04-utf8-title` holds 46 bytes in 29 characters. Whatever interface the new
subcommand takes has to carry such a value unmangled through a shell.

## 2. The format, from the bytes

All integers little-endian.

**Header, 20 bytes:**

| offset | size | measured value | meaning |
|---|---|---|---|
| `0x00` | 4 | `00 50 53 46` | magic, `"\0PSF"` |
| `0x04` | 4 | `01 01 00 00` | version, `0x00000101` in every case |
| `0x08` | 4 | | offset of the key table |
| `0x0C` | 4 | | offset of the data table |
| `0x10` | 4 | | number of entries |

**Index, 16 bytes per entry, immediately after the header:**

| offset | size | meaning |
|---|---|---|
| `+0` | 2 | offset of this entry's key within the key table |
| `+2` | 2 | format: `0x0404` Integer, `0x0204` Utf8 |
| `+4` | 4 | length of the value actually stored |
| `+8` | 4 | maxsize — the space the value occupies |
| `+12` | 4 | offset of this entry's value within the data table |

**Key table:** each key as ASCII with one NUL, back to back, **no padding between keys**. Then padding
with zero bytes so the data table starts on a multiple of 4.

**Data table:** each value in a slot exactly `maxsize` bytes long, back to back, **no alignment between
slots and no padding after the last**. An Integer is a little-endian 32-bit value. A Utf8 value is its
bytes, one NUL, then zeros to fill the slot.

### Worked instances

`c06-empty`, 20 bytes — header only: key table `0x14`, data table `0x14`, count 0.

`c07-one-int`, 52 bytes:

    00: 00 50 53 46 01 01 00 00 24 00 00 00 30 00 00 00   header: keys 0x24, data 0x30
    10: 01 00 00 00                                        count 1
    14: 00 00 04 04 04 00 00 00 04 00 00 00 00 00 00 00    key@0, 0x0404, len 4, max 4, data@0
    24: 41 50 50 5f 54 59 50 45 00 00 00 00                "APP_TYPE\0", padded 0x2D -> 0x30
    30: 01 00 00 00                                        1

`c08-one-utf8`, 172 bytes: key `"TITLE\0"` ends at `0x2A`, padded to `0x2C`; index says `0x0204`,
len 6, max 128; data is `hello\0` then 122 zeros; `0x2C + 0x80 = 0xAC = 172`.

`c23-odd-then-int` settles the slot rule, because every maxsize in the real ten is a multiple of 4 and
`c15` has a single entry:

    AAA  Utf8     max 5   data@0
    BBB  Integer  max 4   data@5     <- an int32 at offset 5: slots are NOT aligned
    CCC  Utf8     max 3   data@9
    DDD  Integer  max 4   data@12

`c01-g1smoke`, the real ten, 504 bytes: key table `0xB4` (20 + 10 × 16), data table `0x118`. The keys
total 100 bytes, which lands exactly on `0x118`, so no key padding. The slots total 224. Every
`make-pkg.sh` package is 504 bytes **whatever its title**, because the data table is sized by maxsize.

## 3. The rules, each measured

| rule | measured by |
|---|---|
| entries are sorted by key, **ordinal byte order** | `c17`: `AB < A_B < Ab < B < aB`. A culture-aware sort would put `aB` beside `AB` |
| the order of the `sfo_setentry` calls does not matter | `c05` sets the ten in reverse and is byte-identical to `c01` |
| output is deterministic | `c01` and `c01b` are byte-identical |
| a Utf8 length is **bytes**, plus one for the NUL | `c04`: 46 bytes, 29 characters, stored length 47 |
| a Utf8 value fits only if bytes + 1 ≤ maxsize | `c09`: 11 bytes in 12 fits; `c10`: 12 bytes in 12 does not |
| an empty string is stored with length 1 | `c14` |
| setting a key twice replaces it; the file does not grow | `c13` is the same size as `c08`, holding the second value |
| maxsize is used as given, odd or not | `c15`: maxsize 5, file 49 bytes |
| an Integer is a signed 32-bit value, decimal or `0x` hex | `c18` `2147483647` → `ff ff ff 7f`; `c20` `-1` → `ff ff ff ff`; `c21` `0x10` → `10 00 00 00` |

## 4. ⚠ Where the reference tool is silently wrong, and what orbsdk does instead

`PkgTool.Core` **exits 0 in every one of these**, which is why `make-pkg.sh` has never noticed:

| case | input | what `PkgTool.Core` did |
|---|---|---|
| `c10`, `c11` | a Utf8 value that does not fit | printed `Error: value does not fit in the maximum size given`, exited **0**, and wrote the file **without the entry** |
| `c19` | `2147483648` | stored `0x00000000` |
| `c12` | `SYSTEM_VER 4294967295` | stored `0x00000000` |
| `c22` | `abc` | stored `0x00000000` |

⚠ **This is a live defect in `make-pkg.sh` today, not a curiosity.** A title of 128 bytes or more —
43 CJK characters at three bytes each is 129 — produces a `param.sfo` with **no `TITLE` at all**, and the
build reports success.

**The rule for the replacement:** byte-identical where `PkgTool.Core` is right, and a **refusal with a
nonzero exit** where it is silently wrong. Every fixture carries an `expect.txt` saying which:
`identical` for 19 of them, `refuse` for `c10`, `c11`, `c12`, `c19` and `c22`. Mirroring a silent
failure for the sake of byte-identity would carry the defect forward under a new name.

## 5. What the writer was given

- this document, sections 1 to 4;
- `tests/orbis-elf/sfo/` — the generator and the 24 fixtures, each an `entries.txt` (the exact
  `KEY<TAB>TYPE<TAB>MAXSIZE<TAB>VALUE` lines fed to the tool, in order), the `param.sfo` it wrote, the
  tool's stdout as `log.txt` (removed on 2026-12-31), and `expect.txt`;
- `tools/orbis-elf.py` (orbsdk's, BSD-2-Clause, itself a clean-room product of ORB-26), where the new
  subcommand goes beside `gp4`;
- `tools/make-pkg.sh`, the call site to change, and `tests/orbis-elf/check.sh`, the test to extend;
- doc-12 on packaging, and ORB-79.3.1's acceptance criteria as the contract.

## 6. What the writer was refused, named in its prompt

- the source of `PkgTool.Core` and of **LibOrbisPkg**, in any repository, fork, mirror or archive;
- the compiled binaries under the predecessor SDK's `bin/` and under `libexec/openorbis/`, including
  anything `strings`, a disassembler or a .NET decompiler would print from them;
- the OpenOrbis PS4 toolchain tree and its release archives;
- third-party descriptions of the `param.sfo` format — wikis, other tools' source, other SDKs. ⚠ Not
  because they are forbidden in themselves, but because this sheet was measured independently of them
  and the writer's work should rest on the same footing; an unexplained difference between a wiki and
  the fixtures is resolved by the fixtures.

Running `generate-reference.sh` is **not** refused: it executes the tool and reads its output, which is
what produced this sheet. The writer does not need to.

## 7. What the writer decided and measured on top of this sheet

Written by the clean-room agent for ORB-79.3.1, from sections 1 to 4, the 24 fixtures and nothing on
section 6's list. `generate-reference.sh` was not run: every rule the fixtures show was enough.

**The interface.** `orbis-elf.py sfo --out <param.sfo> -- KEY TYPE MAXSIZE VALUE ...`, one group of
four words per entry, exactly the columns of `entries.txt`. The entries are argv, not a file on stdin,
so the ten keys, types and maxsizes stay in `make-pkg.sh` as a table, one line each, as the ten
`sfo_set` lines were. Everything after `--` is taken as words, never as options (argparse
`REMAINDER`), so a title that starts with `-`, or is literally `--help`, and an Integer's `-1` go
through. A Utf8 value is taken as the **bytes** the caller passed (`os.fsencode` of the argument), so
the locale Python starts in cannot re-encode a title. The one thing argv cannot carry is a NUL, which
a Utf8 value cannot usefully hold anyway.

**What was measured.** `tests/orbis-elf/sfo/check.sh`, which needs neither `PkgTool.Core` nor a build
and is also run from `tests/orbis-elf/check.sh`: all **19** `identical` fixtures are byte-identical,
all **5** `refuse` fixtures exit 1 with a `FAILED` line naming the entry and the reason, and leave no
file. A one-byte change to `c01`'s bytes is seen (the control). Five titles go through a real bash
quoting round trip unmangled: c04's, `-=Game=-`, `--help`, one with two spaces and a tab, and one of
quotes, `$` and a backtick. On a real `make-pkg.sh` run (g1-smoke's eboot, `ORBS00007`,
`orbsdk G1 smoke`) the new `param.sfo` is byte-identical to the one the previous `make-pkg.sh` wrote
through `PkgTool.Core` in the same minute, and to the one in the main checkout's last g1-smoke stage
(sha1 `6d3124d6…`, 504 bytes). The two `.pkg` files differ in 1456 bytes at equal length; two builds
through the **new** path differ in 1455, because the `.gp4`'s `volume_ts` is the build time. So a
`.pkg` is not reproducible and cannot be compared; `param.sfo` is compared in the stage instead (no
plaintext copy of it is in either package).

**What was decided, where the fixtures are silent.** Each is a refusal, because a refusal can be
relaxed later with a fixture to justify it and a wrong byte on the console cannot be taken back.
`tests/orbis-elf/sfo/check.sh` asserts every row.

| input | orbis-elf | why |
|---|---|---|
| a type other than exactly `Utf8` or `Integer` | refuse | nothing else was measured |
| an Integer with maxsize other than 4 | refuse | only 4 was measured; `+4` of the index would be a guess |
| hex above `0x7fffffff` (`0xffffffff`) | refuse | c12 and c19 show decimal wrapping to 0; hex was measured only at `0x10`. Reading it as `-1` might be right and is unmeasured |
| `-2147483648` | accept | the other edge of the signed range c18 and c20 bound |
| a sign on hex, a leading `+`, spaces, `0X` | `0X` accepted, the rest refused | the integer grammar is `-?[0-9]+` or `0[xX][0-9a-fA-F]+` |
| a key outside `[A-Za-z0-9_]` or empty | refuse | the sort is ordinal on bytes and keys are ASCII in every case; a non-ASCII key would have to pick an encoding |
| a maxsize of 0 or not a decimal number | refuse | |
| a Utf8 value that is not valid UTF-8 | refuse | the type says UTF-8 |
| a word count not a multiple of four | refuse | |
| a key set twice with a different type or maxsize | the last group wins entirely | c13 sets it twice with the same pair; the file is rebuilt from the final set, so nothing of the first survives |
| zero entries | the 20-byte header | c06 |

A refusal writes nothing: every entry is checked before a byte is written, and the file is written to
`<out>.tmp<pid>` and renamed over `<out>`. An existing file at `<out>` is left as it was.

**Gaps in sections 1 to 4, none of which changed a byte.**
- Section 3's "decimal or `0x` hex" does not say what range hex has, and `c21` is the only hex case;
  the table above is the answer taken.
- Section 3's "setting a key twice replaces it" is measured with the same type and maxsize both times;
  the table above says what `orbis-elf` does when they differ.
- Section 2 gives the format field as `0x0404` / `0x0204`: that is the little-endian `u16`, stored as
  bytes `04 04` / `04 02`. Consistent with the worked instance, but easy to write the wrong way round.
- Nothing in sections 1 to 4 was found to be wrong.

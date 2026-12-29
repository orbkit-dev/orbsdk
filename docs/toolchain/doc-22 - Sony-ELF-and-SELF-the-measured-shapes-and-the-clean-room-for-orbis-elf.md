---
id: doc-22
title: 'Sony ELF and SELF: the measured shapes, and the clean room for orbis-elf'
type: specification
created_date: '2026-09-22 21:44'
updated_date: '2026-09-23 10:08'
---
ORB-26 replaces `create-fself` and `create-gp4`, which are GPL-3.0 Go programs, so it is done in a
clean room (CLAUDE.md). This document is both halves of that: **the fact sheet** the writer was
handed, and **the provenance** — what it was given and what it was forbidden to read.

Everything below was measured on 2026-09-22 from four files in `tests/g1-smoke/build/`, all of which
have run on the console:

| file | what it is |
|---|---|
| `g1smoke.elf` | the linker's output, `ET_DYN`, before any post-processing |
| `g1smoke.oelf` | what `create-fself` wrote from it, `e_type` 0xFE10 |
| `eboot.bin` | the fake-signed SELF wrapping that oelf |
| `g1mod.elf` / `g1mod.oelf` / `g1mod.prx` | the same three stages for a loadable module, `e_type` 0xFE18 |

The measuring was done with a throwaway Python script that reads bytes with `struct.unpack_from`, and
with `tools/nids/sceelf.py`, which is orbsdk's own reader (BSD-2-Clause, written for ORB-12 from the
public description of the SCE tags). No tool source was read to produce any of it.

⚠ **Every hex offset here is an instance, not a rule, and the instances have moved.** Two changes
since reshaped those images: the module is `-shared` rather than `-pie` (ORB-62, decision-24) and the
eboot publishes an export library (decision-23, section 10); both are `orbis-elf`'s output now, branded
`ORBSDK-ORB26`. The columns below are what `create-fself` wrote on 2026-09-22, kept as the measurement
they are — `orbis-elf dump <file>` prints today's. Every *rule* here was re-measured against today's
images on 2026-09-23 and holds; where a number was stated as a rule and changed, it is corrected in
place and says so.

## 1. The dynamic tags, as measured rather than as guessed

The SCE tags occupy odd values from `0x61000007` up. Half of them are an offset into
`PT_SCE_DYNLIBDATA` and half a size, and **which is which was established by arithmetic, not by
naming**: a region's offset plus its size had to equal the next region's offset, and the sizes had to
match the values the input ELF's ordinary `DT_RELASZ`, `DT_PLTRELSZ`, `DT_PLTREL` and `DT_SYMENT`
already carried. That pins the ladder:

| tag | meaning | g1smoke.oelf | g1mod.oelf (still `-pie` then) |
|---|---|---|---|
| `0x61000007` | `DT_SCE_FINGERPRINT` | 0 | 0 |
| `0x61000009` | `DT_SCE_ORIGINAL_FILENAME` (strtab offset) | the full host path of the input `.elf` | `"g1mod.elf"` |
| `0x6100000d` | `DT_SCE_MODULE_INFO` | name `g1smoke`, 1.1, id 0 | name `g1mod`, 1.1, id 0 |
| `0x6100000f` | `DT_SCE_NEEDED_MODULE` | libkernel id 1, libSceRandom id 2, libSceSysmodule id 3 | libkernel id 1 |
| `0x61000011` | `DT_SCE_MODULE_ATTR` | 0 | 0 |
| `0x61000013` | `DT_SCE_EXPORT_LIB` | **absent** | name `g1mod`, version 1, id 0 |
| `0x61000015` | `DT_SCE_IMPORT_LIB` | one per needed module, same ids | libkernel id 1 |
| `0x61000017` | `DT_SCE_EXPORT_LIB_ATTR` | **absent** | id 0, attr `0x1` |
| `0x61000019` | `DT_SCE_IMPORT_LIB_ATTR` | id *n*, attr `0x9` | id 1, attr `0x9` |
| `0x61000025` | `DT_SCE_HASH` (offset) | `0x1aaf0` | `0x1e188` |
| `0x61000027` | `DT_SCE_PLTGOT` (**a vaddr**, not an offset) | `0x17c000` | `0xcc000` |
| `0x61000029` | `DT_SCE_JMPREL` (offset) | `0x1a28` | `0xf368` |
| `0x6100002d` | `DT_SCE_PLTRELSZ` | `0xd38` | `0x870` |
| `0x6100002b` | `DT_SCE_PLTREL` | 7 (`DT_RELA`) | 7 |
| `0x6100002f` | `DT_SCE_RELA` (offset) | `0x2760` | `0xfbd8` |
| `0x61000031` | `DT_SCE_RELASZ` | `0x18390` | `0xe5b0` |
| `0x61000033` | `DT_SCE_RELAENT` | `0x18` | `0x18` |
| `0x61000035` | `DT_SCE_STRTAB` (offset) | `0x18` | `0x18` |
| `0x61000037` | `DT_SCE_STRSZ` | `0xac5` | `0x6152` |
| `0x61000039` | `DT_SCE_SYMTAB` (offset) | `0xae0` | `0x6170` |
| `0x6100003b` | `DT_SCE_SYMENT` | `0x18` | `0x18` |
| `0x6100003d` | `DT_SCE_HASHSZ` | `0x298` | `0x1860` |
| `0x6100003f` | `DT_SCE_SYMTABSZ` | `0xf48` | `0x91f8` |

⚠ The three that are easy to get backwards, and the check that catches it: `0x61000029` is JMPREL and
`0x6100002f` is RELA (not the other way round) — at `0x1a28` the entries are relocation type 7,
`R_X86_64_JUMP_SLOT`, and at `0x2760` they are type 8, `R_X86_64_RELATIVE`. `0x61000027` is a
**virtual address** while every other offset-looking tag is relative to the start of
`PT_SCE_DYNLIBDATA`; it is the input's own `DT_PLTGOT`, copied.

## 2. What is inside `PT_SCE_DYNLIBDATA`

That segment has `p_vaddr` 0, `p_memsz` 0 and `p_align` 0x10: it is file-only data the loader reads
and never maps. For `g1smoke.oelf`, `p_offset` 0x1f58c8, `p_filesz` 0x1aff0, the contents are
contiguous and account for every byte:

```
0x00000  0x18    a brand string: "OPENORBIS-HOMEBREW\0" padded to 24 bytes
0x00018  0xac5   strtab   (DT_SCE_STRTAB / _STRSZ); strtab[0] is '\0' as usual
0x00ae0  0xf48   symtab   (DT_SCE_SYMTAB / _SYMTABSZ, 24-byte Elf64_Sym)
0x01a28  0xd38   jmprel   (DT_SCE_JMPREL / _PLTRELSZ, _PLTREL = DT_RELA)
0x02760 0x18390  rela     (DT_SCE_RELA / _RELASZ / _RELAENT)
0x1aaf0  0x298   hash     (DT_SCE_HASH / _HASHSZ)
0x1ad90  0x260   the PT_DYNAMIC array itself
         = 0x1aff0, the segment's filesz exactly
```

Two consequences worth stating, because both look like mistakes until measured:

- **`PT_DYNAMIC` lives inside `PT_SCE_DYNLIBDATA`.** Its `p_offset` is 0x210658, which is
  `0x1f58c8 + 0x1ad90`, and its `p_vaddr` is the same number as its `p_offset` — a value that is not
  a valid address in the image at all. The loader evidently reads the dynamic array from the file.
- **The first 0x18 bytes are a vendor brand, not part of the string table.** `DT_SCE_STRTAB` is 0x18,
  so the tool wrote its own name ahead of the strings. Nothing in the image refers to those bytes, and
  `orbis-elf` writes its own there: `ORBSDK-ORB26`, still padded to 24, because a shorter field would
  move every offset after it.

**The hash table is degenerate and the console accepts it.** `0x298` = 664 = `8 + 4*(1 + 163)`, and
the first words are `nbucket 1, nchain 163, bucket[0] = 1, chain = 0,2,3,4,5,…`: one bucket and a
linear chain over all 163 symbols. A correct ELF hash is not required.

Both still hold on today's eboot (2026-09-23): the blob runs 0x1f9d60 + 0x1adb0 = 0x214b10, which is
`PT_DYNAMIC`'s `p_offset` and its `p_vaddr`, and ends at 0x1b030 = the segment's `p_filesz`; the hash
is `0x29c` = `8 + 4*(1 + 164)` for 164 symbols.

## 3. Symbols are named `<nid>#<libid>#<modid>`

Every dynamic symbol's name in the oelf is the 11-character NID, `#`, the library id, `#`, the module
id, the two ids in Sony's base64 alphabet
`ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-` — so id 0 is `A`, id 1 is `B`.
`g1smoke.oelf`'s imports read `mqQMh1zPPT8#B#B`: library 1 and module 1, which the `DT_SCE_IMPORT_LIB`
and `DT_SCE_NEEDED_MODULE` tags both name `libkernel`. `g1mod.oelf`'s exports read `…#A#A`, library 0
and module 0, which its `DT_SCE_EXPORT_LIB` and `DT_SCE_MODULE_INFO` both name `g1mod`.

The NID itself is public and already reimplemented clean in `tools/orbis-nids.py` (ORB-12, doc-18),
together with the database in `nids/` that says which module each library belongs to.

## 4. The eboot exported nothing, which is the defect ORB-26 existed to fix

Counted with `tools/nids/sceelf.py` on 2026-09-22:

| image | defined symbols | undefined | export libs |
|---|---|---|---|
| `g1smoke.oelf` (executable) | **0** | 161 | **none** |
| `g1mod.oelf` (module) | 1437 (1096 function, 336 object, 3 TLS, 2 notype) | 116 | `g1mod`, id 0, attr 0x1 |

The information was not missing from the input. `g1smoke.elf`'s own `.dynsym` holds **31 defined
GLOBAL or WEAK entries** — `clock_gettime`, `pthread_create`, `usleep`, `open`, `stat`, `lstat`,
`rename`, `unlink`, `sysconf`, `signal`, the `sig*set` family and the whole `tc*` family: orbsdk's
overrides, which are exported because they must preempt libkernel's. `create-fself` drops all 31 when
the ELF type is an executable. That is ORB-26's sixth acceptance criterion, and the reason ORB-62 and
ORB-28 depend on this task.

Fixed, and the shape of the fix is section 10: today's eboot publishes the export library
`libg1smokehost` with the two symbols `eboot-exports.txt` names, and the module exports 1442 with the
same 116 undefined (2026-09-23; the `.dynsym` count is 34 now, the 31 plus the two probe symbols and
`__elf_phdr_match_addr`).

## 5. What the post-link step changes between `.elf` and `.oelf`

Not a re-link: section headers, entry point, and most segment offsets are carried over byte for byte
(`e_shoff` 0x1f5088 in both). What changes:

- `e_ident[EI_OSABI]`, byte 7, becomes `0x09`; it is 0 in the input.
- `e_type` becomes `0xFE10` for an executable (`ET_SCE_EXEC_ASLR`) or `0xFE18` for a module
  (`ET_SCE_DYNAMIC`). The input is `ET_DYN` (3) in both cases. ⚠ **The reason given here was "because
  both are linked `-pie`", and that was the ORB-62 defect showing through the measurement**: a module
  should never have been `-pie`, and since decision-24 it is `-shared -Bsymbolic`. The input is still
  `ET_DYN` either way — `-pie` and `-shared` both produce it — so this row's value is unaffected and
  only its explanation was wrong.
- `PT_GNU_RELRO` becomes `PT_SCE_RELRO`, and **it grows to swallow the GOT page**, the following
  `PT_LOAD` losing exactly the 0x4000 that moved. Input: RELRO vaddr 0x16c000 filesz 0xc080, then
  `PT_LOAD` at 0x17c000 filesz 0x7710 (whose first page is the `DT_PLTGOT` at 0x17c000). Output:
  `PT_SCE_RELRO` 0x16c000 filesz 0x14000, ending exactly at 0x180000, and the following `PT_LOAD`
  starts at 0x180000 with filesz 0x3710. The same happens in the module: RELRO 0xc0000 0x8080 becomes
  0x10000, and the data `PT_LOAD` moves from 0xcc000/0x74b8 to 0xd0000/0x34b8.
- The first `PT_LOAD`'s `filesz` and `memsz` are rounded up to the 0x4000 alignment (0x16ae7c to
  0x16c000).
- `PT_GNU_STACK` is dropped. `PT_INTERP` is kept, and in the executable it appears **twice** — once
  as the input had it and once pointing at file offset 0x4000 — which is either deliberate or
  harmless, but the image with both has run.
  ⚠ **Both images measured here were `-pie`, so both had a `PT_INTERP` to keep. A module has none
  now**: lld writes no `.interp` for `-shared` and has no flag to ask for one, so `orbis-elf` makes
  `PT_INTERP` required for an executable and optional for a module (decision-24). The executable's
  doubled `PT_INTERP` is unchanged.
- `PT_SCE_PROCPARAM` (executable) or `PT_SCE_MODULEPARAM` (module) is added, pointing at data the crt
  already emits (`runtime/crt/crt1.c`, `crtlib.c`). Measured bytes:

```
PROCPARAM   (0x50): u64 size=0x50, char magic[4]="ORBI", u32 entry_count=3,
                    u32 sdk_version=0x01000051, then zeros
MODULEPARAM (0x18): u64 size=0x18, u32 magic=0x3c13f4bf, u32 version=1,
                    u64 sdk_version=0x01000051
```

  `sdk_version` is the value `create-fself` overwrites from its `-sdkver`; the crt's default is
  already the same number, so a replacement can leave it alone or set it.
- `DT_SCE_ORIGINAL_FILENAME` records the path of the input as given on the command line. In
  `g1smoke.oelf` that is an absolute host path including the developer's home directory — a leak a
  replacement should not copy; `g1mod.oelf` has the bare `"g1mod.elf"` only because that build
  invoked the tool from the directory. `orbis-elf` writes the basename.

Re-measured 2026-09-23, every rule here holds with the instances moved: today's eboot takes RELRO
0x170000/0xc098 and `PT_LOAD` 0x180000/0x7760 to `PT_SCE_RELRO` 0x170000/0x14000 and `PT_LOAD`
0x184000/0x3760 — still 0x4000 less — and rounds the first `PT_LOAD` from 0x16c3a4 to 0x170000.

## 6. The SELF container

`eboot.bin` and `g1mod.prx` differ from each other only in sizes, the embedded `e_type`, and the
header size their program header counts imply.

```
0x00  u32   magic 0x1d3d154f
0x04  u8    version 0
0x05  u8    mode 1
0x06  u8    endian 1
0x07  u8    attributes 0x12
0x08  u32   key_type 0x101
0x0c  u16   header_size      0x400 (eboot) / 0x3d0 (the -pie prx; 0x390 for a -shared one, below)
0x0e  u16   meta_size        0x3d0 in both
0x10  u64   file_size        the whole file: 0x19fbd0 / 0xf4000
0x18  u16   num_entries      8 in both
0x1a  u16   flags 0x22
0x20        the segment table, num_entries x 32 bytes
```

Each table entry is `u64 props, u64 offset, u64 filesz, u64 memsz`, and **the entries come in pairs**:
a data entry with props `0x…2804` (bit 0x4 signed, 0x800 blocked) and, before it, a table entry with
props `0x…0004` whose size is the block table for the data entry that follows:
`align(ceil(filesz / 0x1000) * 8, 0x20)`, verified on all eight pairs of both files — 0x16c000 gives
0xb60, 0x14000 gives 0xa0, 0x3710 gives 0x20, 0x1aff0 gives 0xe0 (216 rounded to 224). **Every byte
of every block table is zero**, because the image is fake-signed and nothing checks it. The
`(props >> 20) & 0xfff` field is a small id; section 9 settles what it is.

⚠ **`num_entries` counts segment pairs, not program headers.** It is 8 for the executable's ten headers
and 8 for a `-shared` module's eight, because both have four file-backed segments to sign: the text
`PT_LOAD`, `PT_SCE_RELRO`, the data `PT_LOAD` and `PT_SCE_DYNLIBDATA`.

After the table comes the embedded ELF header at `0x20 + num_entries*32` = 0x120, then its program
headers, then — padded up to 0x10 — a 0x40-byte extended-info block and a 0x30-byte block:

```
u64   paid          0x3800000000000011   ← exactly the --paid the build passes
u64   ptype         1
u64   app_version   0
u64   fw_version    0
u8    digest[32]    32 bytes that differ between the two files
then 0x30 bytes beginning with u32 3, rest zero
```

`header_size` is where that ends: 0x390 + 0x40 + 0x30 = 0x400 for the eboot's ten program headers, and
0x358 padded to 0x360 + 0x40 + 0x30 = 0x3d0 for the nine the `-pie` module had. ⚠ **A `-shared`
module has eight, so its `header_size` is 0x390** — 0x120 + 0x40 + 8*0x38 = 0x320, + 0x40 + 0x30
(measured 2026-09-23 on `g1mod.prx` and `g1probe.prx`). **Segment data starts at
`header_size + meta_size`** — 0x7d0 for the eboot and 0x760 for a `-shared` module, which are the
offsets the first table entry gives — and the 0x3d0 bytes in between are zero but for one `u32`
`0x00010000` at `0x50 * num_entries + 0x30`. For 8 entries `meta_size` is 0x3d0, which is
`0x50 * (num_entries + 1) + 0x100`; that formula should be checked against an image with a different
entry count, and no image in the tree has one yet.

## 7. What `create-gp4` contributed, and what replaced it

Only the `.gp4`, which is an XML project file; the `.pkg` is built by `PkgTool.Core`, which is LGPL
and stays. `tools/make-pkg.sh` used to rewrite the `<rootdir>` of what `create-gp4` emitted (doc-12),
so the shape was already in this repository's own code. `orbis-elf gp4` emits that XML directly,
deriving the rootdir from the file list, and `gp4_patch_rootdir` is gone.

## 8. The clean room: what the writer was given, and what it was refused

Given, all of it either a measurement or orbsdk's own code:

- sections 1 through 7 of this document;
- `tools/nids/sceelf.py`, `tools/orbis-nids.py` and `nids/` (orbsdk's, BSD-2-Clause);
- `runtime/crt/` and `sysroot/ldscripts/orbis.ld` (orbsdk's own, doc-9, doc-19);
- doc-15 and doc-19 on what the loader was measured to do: `DT_INIT` is called and `.init_array` is
  not, the process and module parameter blocks, and that `create-fself` refuses an undefined weak
  symbol nothing provides;
- `tools/make-pkg.sh` and `cmake/orbsdk/package.cmake`, which are the call sites to keep working;
- ORB-26's acceptance criteria as the contract.

Refused, named in the writer's prompt:

- the Go sources of `create-fself`, `create-gp4` and `readoelf`, in the OpenOrbis toolchain, its
  release archives, and any fork or mirror;
- `RetroArch/ps4/orbis-module.ld`, a GPL-3.0 derivative of `link.x`, already excluded by doc-15;
- the predecessor SDK's `link.x`;
- the compiled tool binaries under `libexec/openorbis`, including anything `strings` would print.

The four images in section 1 are output, not source: reading a file a program wrote is not reading the
program.

## 9. What the writer measured on top of this sheet

Written by the clean-room agent after the sheet, from the same four images plus 70 throwaway pairs it
built and ran the reference tool on. Two rows above were wrong and are corrected in place: the tag
numbers of `DT_SCE_PLTREL` and `DT_SCE_PLTRELSZ` were swapped (0x6100002d is the one that holds the
input's `DT_PLTRELSZ`), and `MODULEPARAM`'s magic is a `u32` `0x3c13f4bf` with a `u32` version 1
behind it, not one `u64` — `runtime/crt/crtlib.c` has the struct. The metadata area is not entirely
zero either.

- **The data segment's `p_memsz` is `p_filesz + align(.bss, 16)`.** Neither the input's own `p_memsz`
  nor `.bss`'s address enters it. Found by sweeping `.bss`'s `sh_size` through 20 rebuilds of the same
  image: the output steps by 16, and patching `p_memsz` alone changes nothing. It is what the
  executable's extra 8 bytes in section 5 are — 0xa1c88 rounded to 0xa1c90. Re-verified 2026-09-23 on
  both of today's images, including the `-shared` module: 0x3760 + align(0xa1d18) = 0xa5480, and
  0x34b8 + align(0x76ab8) = 0x79f78.
- **What the `.elf` to `.oelf` step touches, and nothing else.** A byte comparison says: `e_ident[7]`,
  `e_type`, `e_phnum`, the whole program header table, and the `.dynamic` **section** header, whose
  `sh_addr`, `sh_offset` and `sh_size` follow the segment into the appended blob. Everything else is
  the input, byte for byte, with `PT_SCE_DYNLIBDATA` appended at the old file length.
- **The output program headers are a fixed list**: the text `PT_LOAD`, `PT_SCE_RELRO`, the data
  `PT_LOAD`, the parameter segment, `PT_DYNAMIC`, `PT_INTERP`, (an executable's second `PT_INTERP`),
  `PT_TLS`, `PT_GNU_EH_FRAME`, `PT_SCE_DYNLIBDATA`. The input's relro `PT_LOAD` disappears into
  `PT_SCE_RELRO` and `PT_GNU_STACK` is dropped.
  ⚠ **"Fixed" was measured over `-pie` inputs only, and a `-shared` module has no `PT_INTERP`, so it
  ends with eight.** Measured 2026-09-23, `orbis-elf dump tests/g1-smoke/build/g1mod.oelf`:
  `PT_LOAD`, `PT_SCE_RELRO`, `PT_LOAD`, `PT_SCE_MODULEPARAM`, `PT_DYNAMIC`, `PT_TLS`,
  `PT_GNU_EH_FRAME`, `PT_SCE_DYNLIBDATA`. The list is still fixed *given the input's* headers — the
  step copies what the linker wrote and adds the two of its own — which is the property that matters
  for a replacement.
- **Inside the blob**: `strtab` at 0x18, `symtab` aligned to 8 after it, `jmprel`, `rela` and `hash`
  following with no padding, `PT_DYNAMIC` aligned to 16, and nothing after it.
- **The symbol table's shape.** Index 0 is the null entry, **index 1 is a nameless `LOCAL`/`SECTION`
  placeholder**, then the imports in `.dynsym` order, then the exports, then — for a module —
  `module_stop` and `module_start`, weak, undefined, and plain rather than hashed, so nothing can bind
  to them; they are in neither of the input's symbol tables. Every relocation's symbol index is its
  input `.dynsym` index plus one, including index 0, which becomes 1.
- **Imports come from `.dynsym`, exports from `.symtab`.** `g1mod.oelf`'s exports are `.symtab`'s
  GLOBAL and WEAK defined entries **with `st_value != 0`**, in `.symtab` order; the two that rule drops
  are `abort_message`, which sits at `.text+0`, and a TLS object at offset 0. An import keeps only its
  `st_info`; an export keeps `st_info`, `st_other`, `st_shndx`, `st_value` and `st_size`.
  ⚠ **The `st_value != 0` rule is inherited from the reference tool and `orbis-elf` now excepts one
  case**: a symbol that some relocation names is kept even at 0. The case that forced it is
  `__je_tsd_tls`, the first object in a module's TLS block, whose value is legitimately 0 and which a
  `-shared` module reaches through `DTPMOD64`/`TPOFF64` (decision-24). Dropping it left the relocation
  pointing at nothing. `abort_message` at `.text+0` is still dropped, because nothing names it.
- **An executable gets `DT_TEXTREL` 0 and `DT_FLAGS` `DF_TEXTREL`; a module gets `DT_FLAGS` 0.** On
  images with no relocation against a read-only segment at all, in every one of 40 pairs. `DT_INIT`
  and `DT_FINI` are copied when the input has them.
- **The SELF segment table.** A block table's props are `(id << 20) | 0x10004`, not `| 0x4`, and its
  id is the table index of the data entry it serves (1, 3, 5, 7); a data entry's props are
  `(program header index << 20) | 0x2804` — which is why the eboot's four data ids are 0, 1, 2, 9 and
  a `-shared` module's are 0, 1, 2, 7. Every entry's file offset is aligned up to 16, which only one
  boundary in the two images needed. The 32-byte digest is `sha256` of the whole `.oelf`.

**Result: `tools/orbis-elf.py` reproduces `g1smoke.oelf`, `eboot.bin`, `g1mod.oelf` and `g1mod.prx`
byte for byte**, and 64 further pairs, when it is given the reference tool's brand string and the path
the reference tool was handed. Its own two differences are deliberate and named in section 5: the
brand (still 24 bytes, or every offset after it would move) and `DT_SCE_ORIGINAL_FILENAME`, which
becomes the input's basename.

## 10. The export probe, and where a module's import gets its module name

AC6's host half, built after section 9. An executable now publishes an export library
(`tests/g1-smoke/hostexports.c`, listed in `eboot-exports.txt`) and a second module,
`module/g1probe.c`, imports from it. Two symbols, not one: a call is patched through the PLT by
`R_X86_64_JUMP_SLOT` and a data read through the GOT by `R_X86_64_GLOB_DAT`, so a probe with only a
function would leave the object path untested. `tests/orbis-elf/check.sh` asserts both relocation
types, and the values are magic numbers (`0x5a5a00 + a + b`, `0x0badf00d`) so that klog can tell a
bound symbol from an unbound one without any other knowledge.

**A module's import needs a library name, a library id and a module name, and the module name is the
one thing an executable's export library cannot get from `nids/`** — no console ever shipped it. The
answer chosen, over a flag on the importing build and over a naming convention:

- `orbis-elf build --emit-import-db <dir>` writes what the image just published as a **one-module
  database in `nids/` format**. It is a by-product of the command that wrote the export table, so it
  cannot describe a different set from the one published.
- `orbis-nids.py stubs --db <dir>` then generates the link-time stub from that database — the same
  generator that makes the 509 Sony ones (ORB-12), so both sides' NIDs come from one list of names.
- `orbis-elf build --nids nids/ --nids <dir>` on the importing module reads both, so the invariant
  generalises rather than weakens: **the module a library belongs to is always a fact in a database**,
  never a flag and never a name pattern. A library two databases both place is refused outright, so a
  local database cannot move `libkernel`; `check.sh` has that control.

Two consequences, because both look like detail until they bite:

- **The library must be called `libg1smokehost`, not `g1smokehost`.** The stub generator names its
  output `<library>.so`, which is what `DT_SONAME` and `DT_NEEDED` carry, and `-l` prepends `lib` —
  which is why every Sony library in `nids/` is already `libkernel`, `libScePosix` and so on.
- **The `#lib#mod` suffixes of the two sides do not match, and must not be compared.** They are
  per-image indices: the publisher writes `#A#A` because its own library and module are 0, the importer
  `#B#B` because the same library is its first import. The names match; the ids never do.

The export library is purely additive: against the same `g1smoke.elf` built without it, the delta is
0x80 bytes of `PT_SCE_DYNLIBDATA` content — two symbol table entries, three strings, eight bytes of
hash and the two new tags — and **not one byte of any loadable segment**, compared segment by segment.
Two program headers change as a consequence: `PT_DYNAMIC` grows by 0x20 and moves by 0x60, and the
dynlibdata segment's `p_filesz` grows by 0x80. So the file's first differing byte is at 0x128, in the
program header table, not at the start of the dynamic data. Built without an export list, the eboot is
still byte-identical to `create-fself`'s.

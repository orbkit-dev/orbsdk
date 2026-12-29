---
id: doc-32
title: 'The PS5 image writer: choices, unverified points and its clean room'
type: specification
created_date: '2026-12-29 15:45'
updated_date: '2026-12-29 17:00'
---
**Status: checked on files only. No image this writer made has run on a PS5; gate G3 (ORB-101) is that test.**

ORB-99. `tools/orbis-elf.py build --target prospero` writes the PS5's image and its container. The driver
`prospero-elf` chooses that target by itself. The measured facts are in doc-31 and doc-30. This document holds
what the writer does with them, what it had to decide, and what nobody has tested.

## 1. What differs from the PS4's writer

| | PS4 (doc-22) | PS5 |
|---|---|---|
| the linker's segments | reshaped: RELRO grows, the data segment moves | kept |
| the tables | appended to the file in `PT_SCE_DYNLIBDATA` | written in place of the last segment |
| the rest of the linker's file | kept, with its section headers | cut off; no section headers |
| program headers | 8 to 10 | 14, always the same list |
| table tags | offsets, Sony's numbers | addresses, ELF's numbers |
| library ids | imports from 1, own library 0 | imports from 0, own library after them |
| symbol hash | one chain | a bucket per symbol, SysV hash |
| symbol 1, `module_start`, `module_stop` | present | absent |
| container entries | a pair per loaded segment | those, and a pair for the path, segment 12 |
| program authority id | `0x3800000000000011` | `0x3100000000000002` |

Before the last segment only this changes: the ELF header, the program headers, the first GOT entry, which has
to hold the new address of the dynamic array, and the SDK version when `--sdk-version` asks for one.

The two formats share the ELF reader, the lookup of imports, the choice of exports, the import database, the
container and the dumper. `tools/nids/sceelf.py` has the one table of the tag numbers that differ.

`EI_OSABI` was called `EI_ABIVERSION` in the PS4's writer and in doc-22. The byte written, number 7, was right.
`dump` now shows both bytes.

## 2. Choices

**All 14 segments, the file-only ones included.** Every system executable has them, so leaving one out would be
a difference to explain if the loader refuses the image. They cost under 300 bytes. Segment 12 holds the base
name of the input, segment 13 is empty, and segment 14 is 72 zero bytes, its most common content in the dump. The
dump may have lost what was there.

**The build id is the SHA-1 of the finished image**, computed with the id's own 20 bytes zero. The same input
gives the same id.

**`EI_ABIVERSION` is 2 for an executable and 3 for a module.** All executables have 2. 459 of 581 modules have 3.

**The constructor array tags are zero.** All system images have that. The crt finds the arrays through the
linker's symbols, so it does not need the tags. A loader that reads them finds nothing and cannot run a
constructor twice, which was the open risk in doc-31 section 6.

**`DT_NEEDED` names the module's file**, taken from the database's `file`. For most modules that is the module's
name. For `libSceSaveData_native` it is `libSceSaveData.native.prx`, and no file has the module's name. System
images are not consistent: they ask for `libSceAudiodec.native.prx`, but for `libSceNgs2.prx` and
`libSceVdecCore.prx`, which both exist in a native form too. The writer names the native file, because that is
the one the database describes (doc-30).

**A needed module's version comes from the database** too. The PS4's writer always writes 1.1.

**A symbol at address 0 is exported.** The PS4's writer drops it. On the PS5 the code starts at address 0, so that
rule would drop a module's first function without a word. No system image exports a function at address 0.

**A thread-local relocation of the module's own block names symbol 0**, as in system images. The linker names the
variable.

**An empty data segment gets 16 bytes of the zeros behind it.** A small program can have `.bss` and no `.data`.
No system image has a data segment without file bytes, and the container would hold an empty entry.

**The input has to be `prospero.ld`'s.** The writer refuses other segments, a section it would throw away, a
pointer into the linker's tables, a relocation outside segments 4 and 8, and an image without a GOT.

**The container is that of two titles that run on the console** (doc-29 section 3). It is the PS4's (doc-22 section
6) with three differences:

- a sixth entry pair carries segment 12, the path. Its data is the last entry;
- the file size field is the end of that data rounded up to 16;
- the bytes of segment 13, the library versions, follow the path's data without rounding and outside the file size.
  Our segment 13 is empty, so nothing is there. The file is then padded with zeros up to its file size.

The default authority id depends on the target. `--paid` changes it.

**`DT_DEBUG` and `0x61000011` are left out.** The two titles have both, with the value 0. Of the system executables 2
of 58 have `DT_DEBUG` and none has `0x61000011`, which only 13 modules made in the older way have. So the console
runs images with them and images without them, and an entry that says 0 in one group and is missing in the other
does not look like something the loader needs. If an image is refused for no visible reason, adding them is a cheap
trial: `0x61000011` goes after `0x61000043`, and `DT_DEBUG` before `DT_RELA`.

## 3. What is measured on titles that run, and what is not

Seen in both titles, and written the same way: 12 entries and their flags, the zero digests, the header size, the
authority id with type 1 and both versions 0, all five `PT_LOAD` in entries, the path in an entry, and `DT_INIT` and
`DT_FINI` in the dynamic array. One title has our magic and our metadata size. The other has `54 14 f5 ee` and a
metadata size larger by `0x100`.

Not verified, the most likely reason for a refusal first. Change one of these at a time.

1. **`Need_sceLibcInternal` is not imported.** All system executables import it (doc-31 section 6).
2. **`DT_INIT` and `DT_FINI` need a pair in the program or in crt1.** The writer copies the linker's tags and adds
   none. Every system executable and both titles have them.
3. **The constructor array tags are zero** and the crt walks the arrays (section 2). Whether the loader would
   have done it is P3.
4. **The SDK version is the console's own firmware**, `0x13600007`. A title with `0x02000009` runs, so an older one is
   accepted and `--sdk-version` can write it. What a higher number than a console's firmware does is not known.
5. **Segment 13 is empty, and so is the end of the file.** In the titles there are library versions. The empty form
   is that of the system executables, which were not seen in a container. Segment 14 is in no entry.
6. **`DT_DEBUG` and `0x61000011` are missing** (section 2).
7. **`PT_TLS` aligned to 32.** System images have at most 16.
8. **`EI_ABIVERSION` 3 in a module**, and a module's container as a whole. Both titles are executables.
9. **`TPOFF64` and `DTPOFF64`.** No system image has them. They are passed through. A module with jemalloc in it
   would have `TPOFF64`.
10. **Which file name the loader wants** where a module has a native and a plain file (section 2).
11. **An executable that exports.** The layout is a module's. No system executable exports anything.
12. **The order of symbols**: imports first, then exports. System modules mix them.

If the image loads and a call goes to the wrong place, look at the hash first: an export is found by
`NID#library#module` (doc-31 section 2), so the publishing module's own two names are part of the key.

## 4. How it is checked

`tests/prospero-elf/check.sh` links small programs and modules, converts them and applies the rules of doc-31.
The rules are written out again there, with their numbers, and do not use the writer's code. With
`--dump <dir>` the same rules are applied to a decrypted firmware. All 51 executables under 6 MB keep them, and 534
of 564 modules. The other 30 are the 13 of doc-31 section 1, and 17 that differ in one thing: library versions in 9,
unprotected exports in 5, and one each with other library ids, a constructor array and the RELRO end. The test also breaks an image in one place at a time, each dynamic tag included, and expects a rule
to notice.

The container's rules are written out there in the same way, with the numbers of the two titles. The controls are the
PS4's authority id, ten entries, a file size that is not rounded, and others. The rule for library versions is
checked on an image that gets some bytes there, because ours has none.

The PS4's output is the same as before, byte for byte: `.oelf` and SELF of the smoke test's executable, of the same
with an export library, and of its two modules.

## 5. The clean room

Written on 2026-12-29 by an agent that started without the project's session. It was given:

- this repository, with doc-31 as the fact sheet, and doc-15, doc-19, doc-22, doc-29 and doc-30;
- `tools/orbis-elf.py` and `tools/nids/`, which are orbsdk's own;
- decrypted system images of firmware 13.60, to measure with its own scripts: headers, tables, counts. No code was
  disassembled and no byte of them is in the repository;
- three linked PS4 images of this project, for the comparison of the PS4's output;
- after the first version was finished, measurements of the `eboot.bin` of two homebrew titles that run on the
  console: entry count, sizes, flags, the authority id, some dynamic tags. They are in doc-29 section 3. They describe
  output files. The agent got neither the files, nor the titles' source, nor the name or source of the tool that made
  them.

It was forbidden to read, search for or run:

- `ps5-payload-dev` in any form, and the `PS5_Vulkan` repository;
- any other tool that makes a SELF or signs one: `create-fself`, `make_fself`, `readoelf`, `create-gp4`,
  OpenOrbis, LibOrbisPkg and their forks, as source or as programs;
- other checkouts on the same machine, and the web.

What it found beyond the sheet, or had to correct in it, is in doc-31 itself.

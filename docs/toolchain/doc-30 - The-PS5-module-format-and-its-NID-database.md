---
id: doc-30
title: 'The PS5 module format and its NID database'
type: specification
created_date: '2026-12-29 13:20'
updated_date: '2026-12-29 13:20'
---
**Status: the reader, the database and the import stubs work on files. Nothing linked against these
stubs has run on a PS5 yet; that is gate G3 (ORB-101).**

ORB-97. The PS4's database and the generator are doc-18. This document holds what differs.

## The module format

The facts come from OpenProspero's `docs/research/s12-format-prospero.md`, measured there on 7.00, and
were checked here against a decrypted firmware 13.60. All 640 plain ELF images in it are read whole:
every symbol gets a library and a module.

| | PS4 | PS5 |
|---|---|---|
| where the tables are | `PT_SCE_DYNLIBDATA`; the tags hold offsets into it | a `PT_LOAD` without permissions; the tags hold addresses |
| string table, its size, symbol table | `0x61000035`, `0x61000037`, `0x61000039` | ELF's own 5, 10, 6 |
| symbol table size | `0x6100003F` | the same |
| original file name | `0x61000009` | `0x61000041` |
| module, needed module | `0x6100000D`, `0x6100000F` | `0x61000043`, `0x61000045` |
| exported, imported library | `0x61000013`, `0x61000015` | `0x61000047`, `0x61000049` |
| SDK version in a program's parameters | `+0x10` | `+0x14` |
| SDK version in a module's parameters | `+0x10` | the same |

The layout of the tag values, the NID hash and the `NID#library#module` symbol names are the same.

**The image decides, not the console.** An image with `PT_SCE_DYNLIBDATA` has the PS4 format. On 13.60
one module does: `/system/common/lib/store.prx`. The other 639 have the PS5 format.

## Two files for one module

16 modules come as `<name>.native.sprx`, and 13 of them also as a plain `<name>.sprx`. The exports say
what the plain file is for: it has every name that the PS4 database has for that module, and where the
native file of a graphics module needs `libSceAgc`, the plain one needs only `libSceGnmDriver`. The plain
file serves PS4 programs. The database describes what a PS5 program gets, so it takes the native file and
leaves out the plain one.

That is a conclusion from the files, not from a running program. What it changes:

- `libSceMsgDialog` and `libSceSaveDataDialog` export a library called `libSceMsgDialog.native` and
  `libSceSaveDataDialog.native`. The library to link is that one.
- The save data module is called `libSceSaveData_native`, and so is its library.

## The database

`nids/prospero/`: 387 modules, 514 libraries, 33,026 named symbols of 289,935 exported. It is made from
`system/common/lib` and `system_ex/common_ex/lib`, and `tools/orbis-nids.py` reads both.

Names come from ps4libdoc, at the commits doc-18 pins, and from orbdata's `names/`. A name is kept only
where a module exports its NID. Two further sources are not used, for their terms: `sce_symbols` has no
licence, and `ps5rs` is GPL-2.0-only.

| library | exported | named |
|---|---|---|
| libkernel | 1284 | 1015 |
| libScePosix | 197 | 195 |
| libSceVideoOut | 226 | 108 |
| libScePad | 212 | 150 |
| libSceAudioOut | 77 | 43 |
| libSceAgc | 249 | 0 |
| libSceAgcDriver | 119 | 0 |

**There is no stub for `libSceAgc` and `libSceAgcDriver`.** Neither source names one function of them, and
a library without a named export gets no entry. A program that needs them needs another source of names
first.

Argument counts come only from the sysroot's headers. The ports' sources, which the PS4 database also
reads, declare the PS4's functions.

To make it again:

```sh
ORBSDK_TARGET=prospero scripts/build-sysroot.sh
ORBSDK_TARGET=prospero tools/orbis-nids-bootstrap.sh --dump <dir> --firmware 13.60 --orbdata <dir>
```

`<dir>` after `--dump` holds a decrypted firmware. It stays outside the repository.

## The stubs

`scripts/build-sysroot.sh` makes 514 import libraries for `prospero`. The runtime archives take 227
names from the PS4's libkernel, and the PS5's stubs have all of them. That was measured with the PS4's
archives, because the PS5's are not built yet (ORB-100). `tests/nids/check.sh` repeats it, and
checks the reader on images it makes itself; `--dump <dir>` adds a real firmware.

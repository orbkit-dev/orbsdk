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
| SDK version in the parameters of a program or a module | `+0x10` | `+0x14` |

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

`nids/prospero/`: 390 modules, 529 libraries, 34,347 named symbols of 290,617 exported. It is made from
`system/common/lib` and `system_ex/common_ex/lib`, and `tools/orbis-nids.py` reads both.

Names come from the pinned orbabi, which has them from ps4libdoc and `ps5rs`, and then from ps4libdoc at the
commits doc-18 pins. See decision-34. A name is kept only where a module exports its NID. `sce_symbols` is not
used, because it has no licence.

| library | exported | named |
|---|---|---|
| libkernel | 1284 | 1178 |
| libScePosix | 197 | 197 |
| libSceVideoOut | 226 | 191 |
| libScePad | 212 | 189 |
| libSceAudioOut | 77 | 70 |
| libSceAgc | 249 | 226 |
| libSceAgcDriver | 119 | 115 |

A library without a named export gets no entry. Two of orbabi's lists do not reach the database whole.
`libkernel_sys` is the system's own and no program loads it. `libSceSaveData` is the file for PS4 programs, and a
PS5 program gets `libSceSaveData_native`.

Argument counts come only from the sysroot's headers. The ports' sources, which the PS4 database also
reads, declare the PS4's functions.

To make it again:

```sh
ORBSDK_TARGET=prospero scripts/build-sysroot.sh
ORBSDK_TARGET=prospero tools/orbis-nids-bootstrap.sh --dump <dir> --firmware 13.60 --no-fetch
```

`<dir>` after `--dump` holds a decrypted firmware. It stays outside the repository.

## The stubs

`scripts/build-sysroot.sh` makes 529 import libraries for `prospero`. The runtime archives take 227
names from the PS4's libkernel, and the PS5's stubs have all of them. That was measured with the PS4's
archives, because the PS5's are not built yet (ORB-100). `tests/nids/check.sh` repeats it, and
checks the reader on images it makes itself; `--dump <dir>` adds a real firmware.

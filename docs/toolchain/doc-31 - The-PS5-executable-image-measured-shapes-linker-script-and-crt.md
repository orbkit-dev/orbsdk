---
id: doc-31
title: 'The PS5 executable image: measured shapes, linker script and crt'
type: specification
created_date: '2026-12-29 15:00'
updated_date: '2026-12-29 15:45'
---
**Status: measured on files. No image that orbsdk linked has run on a PS5; gate G3 (ORB-101) decides
whether this is enough.**

ORB-100, and the fact sheet for ORB-99. Everything in sections 1 to 4 was counted on 2026-12-29 over the 639
decrypted PS5-format images of firmware 13.60: 58 executables and 581 modules. The dynamic tags and the
tag values are in doc-30. Sections 2 and 3 use the 613 images under 6 MB, 50 of them executables. No Sony
bytes are here: only numbers, layouts and counts.

Corrected the same day by the writer of `orbis-elf`'s PS5 format, who measured the images again: the program
header count, the hash of an export, the contents of segments 12 and 14, the constructor array tags, and
three rules that a few images break. `tests/prospero-elf/check.sh --dump <dir>` repeats most of it.

## 1. ELF header and segments

| field | executable | module |
|---|---|---|
| `e_type` | `0xFE10` | `0xFE18` |
| `EI_OSABI` | 9 | 9 |
| `EI_ABIVERSION` | 2 in all 58 | 3 in 459, 2 in 101, 1 in 21 |
| `e_flags`, section headers | 0, none in 56 | 0, none in 577 |
| `e_phentsize`, `e_phnum` | 56, 14 | 56, 14 in 571, 13 in 10 |
| rest of the page after the program headers | zero | zero |

All 58 executables and 568 of the modules have this segment order:

| # | type | flags | notes |
|---|---|---|---|
| 1 | `PT_LOAD` | X (1) | code. Address 0, file offset `0x4000`: the headers are in no segment |
| 2 | `PT_LOAD` | R (4) | read-only data |
| 3 | `PT_GNU_EH_FRAME` | R | alignment 4 |
| 4 | `PT_LOAD` | RW (6) | RELRO: relocated constants, the parameters, the GOT with `DT_PLTGOT` |
| 5 | `PT_GNU_RELRO` | R | address, file size and memory size of segment 4; alignment 1 |
| 6 | `PT_TLS` | R | always there. Empty in 51 executables: address, sizes and alignment 0 |
| 7 | `PT_SCE_PROCPARAM` `0x61000001`, or `PT_SCE_MODULEPARAM` `0x61000002` | R | inside segment 4; alignment 8 |
| 8 | `PT_LOAD` | RW (6) | data and `.bss` |
| 9 | `PT_LOAD` | none (0) | the dynamic tables |
| 10 | `PT_NOTE` | 0 | a GNU build id of 20 bytes, inside segment 9; alignment 4 |
| 11 | `PT_DYNAMIC` | RW (6) | inside segment 9; alignment 8 |
| 12 | `0x6FFFFF00` | 0 | file only, alignment 16: `PATH`, a u32 with the bytes that follow it, a u32 with the string's length and its zero, a build path, padding to 4 |
| 13 | `0x6FFFFF01` | 0 | file only: library versions; empty in all executables, and then every field is 0 |
| 14 | `PT_NOTE` | 0 | file only, alignment 4: 24, 48, 72 or 96 bytes, all zero in the dump. 72 is the most common |

**13 modules, all in one application, have another order**: 13 or 14 segments, with the parameters, the dynamic
array, TLS and the unwind header after segment 8.

Rules that hold in every image:

- `p_paddr` equals `p_vaddr`, and `p_align` of a `PT_LOAD` is `0x4000`.
- `p_vaddr` and `p_offset` are congruent modulo `0x4000`, segment 9 included.
- Segments 1, 2, 4 and 8 start on a page, each on the first page after the one before. File order is address
  order.
- **Segment 4 ends on a page in memory** and usually not in the file, so `p_memsz` is larger than
  `p_filesz`. In 14 modules, the 13 and one more of that application, only `PT_GNU_RELRO` does.
- **Segment 9 does not start on a page.** It begins at the first multiple of 16 after segment 8's memory, and
  at the next file offset congruent to that.
- The file ends where its last segment ends.
- The entry point of an executable is in segment 1. It is 0 in 578 of 581 modules.

## 2. Inside segment 9

    string table, symbol table, DT_JMPREL, DT_RELA, hash, (build id), PT_DYNAMIC

- The string table starts at the segment's first byte. The symbol table follows at the next multiple of 8,
  and the rest follow without a gap. The dynamic array begins 40 bytes after the hash: the build id is
  there, 36 bytes and padding.
- The dynamic array ends with one `DT_NULL`, which is the last entry of the segment `PT_DYNAMIC`.
- `DT_SCE_HASHSZ` (`0x6100003D`) is `(2 + nbucket + nchain) * 4`, `nchain` is the number of symbols, and
  `nbucket` equals `nchain`.
- **The hash of an import is ELF's SysV hash of its plain name**, not of `NID#library#module`: 37,017 of
  37,028 imports with a known name.
- **The hash of an export is the SysV hash of `NID#library#module` with the names written out**, for example
  `<nid>#libSceRandom#libSceRandom`, and not the encoded ids its symbol name has: 150,762 of 150,762 exports.
- A chain runs from the highest symbol index to the lowest.

**Order of the dynamic tags**, the same in all 58 executables, apart from a `DT_DEBUG` before `DT_RELA` in 2 and
a `DT_NEEDED` without a needed module in 2 others:

1. for each needed module: `DT_NEEDED`, `0x61000045` (needed module), then per library imported from it
   `0x61000049` (import library) and `0x61000019` (its attributes);
2. `0x61000043` (own module), `0x61000041` (original file name); a module may have
   `DT_SONAME` before them, and `0x61000047` with `0x61000017` for each exported library follows them;
3. `DT_RELA`, `DT_RELASZ`, `DT_RELAENT`, `DT_RELACOUNT`, `DT_JMPREL`, `DT_PLTRELSZ`, `DT_PLTGOT`,
   `DT_PLTREL`, `DT_SYMTAB`, `DT_SYMENT`, `DT_STRTAB`, `DT_STRSZ`, `DT_HASH`;
4. `DT_PREINIT_ARRAY`, `DT_PREINIT_ARRAYSZ`, `DT_INIT_ARRAY`, `DT_INIT_ARRAYSZ`, `DT_FINI_ARRAY`,
   `DT_FINI_ARRAYSZ`, `DT_INIT`, `DT_FINI`;
5. `0x6100003F` (symbol table size), `0x6100003D` (hash size), `DT_NULL`.

`DT_FLAGS`, `DT_FLAGS_1` and `DT_TEXTREL` are in none. `DT_DEBUG` is in 2. `DT_INIT` and `DT_FINI` are in every
executable and every module.

**The constructor array tags are zero.** `DT_INIT_ARRAY`, `DT_FINI_ARRAY` and their sizes are 0 wherever they
are present, and `DT_PREINIT_ARRAYSZ` is 0 in all but `libSceLibcInternal`. `DT_PREINIT_ARRAY` often holds an address.

**Numbers in the tags:**

- The own module has id 0. Needed modules have 1 to n, in order.
- **Import libraries have 0 to k-1, and export libraries follow from k.** On the PS4 the exported library
  has 0. 556 modules and all executables number them so.
- Module version `0x0101` in most, `0x0100` in some; library version 1.
- Attributes of an import library `0x9` (`0x1` in a few), of an export library `0x1`.
- A needed module's version is the version that module gives itself, with few exceptions.
- `DT_NEEDED` is the needed module's name with `.prx` in 3,754 of 3,913 cases. The rest name a file that is not
  called like its module: `libSceAudiodec.native.prx` for `libSceAudiodec`, `libSceSaveData.native.prx` for
  `libSceSaveData_native`.
- The original file name is a build path. orbsdk writes the base name (doc-22).

## 3. Symbols and relocations

- Symbol 0 is empty. There is no nameless section symbol, which the PS4's images have at 1.
- An import has value 0, section 0, `st_other` 0. An export has `st_other` 3 (protected).
- In executables every symbol is an import. In modules imports and exports are mixed.
- `R_X86_64_RELATIVE` entries come first in `DT_RELA`, and `DT_RELACOUNT` is their number. The other types
  are `64`, `GLOB_DAT` and, in 18 modules, `DTPMOD64`. `DT_JMPREL` has `JUMP_SLOT` only, with addend 0.
- `RELATIVE` is in address order. The rest is ordered by symbol, then by address. `DTPMOD64` names symbol 0;
  every other relocation with a symbol names an import.
- Relocated places are in segments 4 and 8 only.
- The first GOT entry at `DT_PLTGOT` holds the address of `PT_DYNAMIC`. A jump slot's initial content is an
  address in segment 1.
- `DT_INIT` and `DT_FINI` point into segment 1.

## 4. The parameters

Process parameters, `0x60` bytes in all 58:

| offset | value | meaning |
|---|---|---|
| `0x00` | `0x60` | size |
| `0x08` | `ORBI`, then 5 | magic, entry count |
| `0x10` | `0x13590001` in 55, `0x12090001` in 2, `0x12590001` in 1 | **not known** |
| `0x14` | `0x13600007` in 55, `0x10000035` in 2, `0x12000000` in 1 | SDK version |
| `0x18`, `0x20` | pointers to strings, or null in 17 | process name, main thread's name |
| `0x28` | null in 46; otherwise a pointer to a number near 700 | **not known**; a thread priority is a guess |
| `0x30` | null in 49; otherwise a pointer to a size such as `0x400000` | **not known**; a stack size is a guess |
| `0x38` | pointer to `0xA8` bytes | libc parameters |
| `0x40` | pointer to `0x40` bytes, all null after the size | memory parameters |
| `0x48` | pointer to `0x20` bytes, all null after the size | file system parameters |
| `0x50` | 0 | **not known** |
| `0x58` | 1 in 55, `0x311` in 2, 0 in 1 | **not known** |

libc parameters: entry count 14 at `0x08`; heap size at `0x10`; extended heap flag at `0x20`, null in 25; a
`malloc` table of `0x78` bytes at `0x30` whose second word is 2; a `new` table of `0xC0` bytes at `0x38` whose
second word is 3. **All 58 import the object `Need_sceLibcInternal` from `libSceLibcInternal` at `0x48`.**

Module parameters, `0x20` bytes in all 581: size, magic `0x3C13F4BF`, 3, then `0x13590001` at `0x10` in most,
the SDK version at `0x14` (`0x13600007` in 540), and 1 or 0 at `0x18`.

## 5. The linker script

`sysroot/ldscripts/prospero.ld` makes these segments itself, with a `PHDRS` command, so the post-link step
has less to do than on the PS4:

- **The tables come last**, in the order of section 2. The step can replace the whole segment and move
  nothing else in the file.
- The parameters are inside RELRO, so `.data.sce_process_param` does not start on a page.
- `. = ALIGN(0x4000)` starts each page, not an alignment on the first section. When that section is empty,
  lld drops it together with its alignment, and the segments of a small module shared a page.
- `.relro_end` rounds the memory size of segment 4 up to a page without adding to the file.

What the linker's output still has or lacks: `e_type` `ET_DYN`, 9 program headers, section headers, plain
symbol names, `DT_NEEDED` with `.so`, `DT_FLAGS_1` and `DT_DEBUG`, and no parameter segment. The parameters
are found by section name, `.data.sce_process_param` or `.data.sce_module_param`, as on the PS4.

`PT_TLS` is aligned to 32, because the PS4's loader needs it (doc-19). The PS5's loader is not measured (P3).

## 6. The crt

`crt1.c`, `crtlib.c` and `start.S` are shared; the PS5's parameters are in `param_prospero.h`. The start path
is the PS4's: the crt walks `.init_array`. **The PS5's loader does not** (P3, for an executable): a constructor of
`tests/prospero-hello` ran once. The tags are zero (doc-32), so this says nothing about a loader that finds them set.

System executables have a `DT_INIT` and a `DT_FINI`. crt1 defines an empty `_init` and `_fini`, so ours have them.

**The import of `Need_sceLibcInternal` is required.** Without it the process stops before the entry point:
`libkernel` raises `0xA0020103` when the heap setup of `libSceLibcInternal` fails, and that setup fails when it
finds no libc parameters. Measured on 13.60 with two images that differ only in this import. Why the import makes
the parameters visible is not known. `-DORBSDK_CRT_NO_LIBC_INTERNAL` leaves it out.

The word at `0x0c` of the libc parameters is 1, the heap size `0x10000000` and the extended heap flag 1, as in titles
that run. They were set before the import was added and are not known to be needed: with them and without the import,
the process stopped at the same place.

The SDK version is `0x13600007`, the test console's firmware (`plan.md` section 9, decision E), and the console
accepts it. Whether a console on an older firmware refuses that is not measured.

# An import's call sites in a console module — what tools/orbis-callsites.py measures

Status: measured 2026-09-23, host-side, no console run. ORB-85, for ORB-79.2.

Why it exists: a callee's own behaviour bounds a signature from below ("it reads N registers, so at
least N arguments"), and what a caller passes bounds it from above. Sony's own applications are
callers of the whole Sce surface, so the missing step was between "this module imports X" and "here
are the places it calls X". This tool is that step and stops there.

## What it will not do, and the numbers behind the refusal

It reports addresses. It does not read the argument set-up at a call site by scanning backwards from
the call, because that was tried twice on 2026-09-23 against a known answer key and failed twice:

| rule | right | of |
|---|---|---|
| a function's arity from "which argument register is read before written" | 0 | 3 |
| a syscall's arity from the highest argument register a caller writes first | 8 | 40 |
| the same, intersected over all callers | 9 | 28 |

Both are one mistake in two costumes: a backward instruction scan is not dataflow. Past the first
branch the argument registers are scratch, and a thunk hides the real body. The set-up has to be read
by running to the call and looking, which is sigprobe's job in another repository. The refusal is in
the tool's docstring so the next person does not re-derive it.

## Scope: NPXS only

`/system_ex/app/` holds Sony's own applications (`NPXS*`) and retail titles (`CUSA*`). Only the
former are in scope, and the reason is a count rather than caution: a retail eboot adds its publisher
as a rights holder — a stranger to the question of Sony's interface — for zero necessity, because
Sony's own applications answer the same question. The console's `/system_ex/app/` listing on
2026-09-23 held 8 `CUSA*` and 21 `NPXS*`; none of the 8 was fetched.

The tool refuses a path with a non-NPXS title id in it. ⚠ That is a reminder, not a guarantee: it
cannot see through a rename, and a path check is the only thing in reach — an eboot carries no
content id. Nothing fetched enters the repository either; the two eboots below were fetched into a
scratch directory, measured, and deleted.

## The shape of a console image, as measured

Both fixtures: `/system_ex/app/NPXS20001/eboot.bin` (12 832 648 bytes) and
`/system_ex/app/NPXS20103/eboot.bin` (3 147 176 bytes), plus the cached
`console/system/common/lib/libSceIme.sprx`. A SELF read over GoldHEN's FTP comes out decrypted, so
all three are plain `elf64-x86-64`.

- **No section headers at all** — `e_shnum` 0 in all three. `llvm-objdump -d` still disassembles
  them: it synthesises one section per segment (`PT_LOAD#0`) with the segment's own vaddr. That is
  why the disassembler is the pinned `llvm-objdump` and not a byte pattern: `e8` is a `call rel32`
  and also a byte in a jump table, and a grep cannot tell them apart.
- **The PLT is bind-now**: a 16-byte entry of `jmp *slot(%rip)` followed by ten `int3`. No PLT0, no
  `push`/`jmp` header, no `endbr64` (this console predates CET). A caller's target is the `jmp`'s own
  address.
- **One PLT entry per JUMP_SLOT relocation**, found by scanning the text for a `jmp *disp32(%rip)`
  whose target is a slot the relocation table writes — nothing in the image points at the PLT.
  2746 of 2746 in NPXS20001, 1100 of 1100 in NPXS20103, 38 of 38 in libSceIme.
- **`DT_SCE_JMPREL` is `R_X86_64_JUMP_SLOT` and nothing else** in all three.
- **`.eh_frame_hdr`'s search table is the only account of function boundaries** a stripped image
  carries: version 1, table encoding 0x3b, one entry per FDE, sorted, and the FDE gives a real extent
  rather than "up to the next symbol". 30 489 FDEs in NPXS20001, 6862 in NPXS20103, 266 in
  libSceIme. An eboot exports nothing, so a containing function is `fn_<addr>` with an extent and no
  name; a `.sprx` names the ones its exports start.

## An import is not always called through its PLT entry

This is the finding that changed the tool's shape. In NPXS20001, 736 imports have a PLT entry that
**nothing calls**, directly or indirectly. All 736 are named by an `R_X86_64_64` relocation, which
writes the callee's own address into a data word: a pointer table, a vtable, a VFS. So the import
list starts from the symbol table rather than from the relocation table, and the report keeps three
things apart:

- a PLT entry and its GOT slot, with the direct call and tail-call sites that reach it;
- a **pointer**: a data word the loader fills with the callee's address. Where it is called from is
  usually not decidable from the image — an indexed `call *(%rax,%rcx,8)` names no address — and the
  report says the pointer's address rather than implying either use or disuse;
- **0 call sites** for an import that is named and never called, which is a different answer from
  "not imported", where the tool fails instead.

22 of NPXS20001's 2768 imports and 2 of libSceIme's 40 have no PLT entry at all, only a pointer.

## What the classes are

| class | what it is |
|---|---|
| `call` | a direct call to the PLT entry |
| `tail` | a direct `jmp` to it: a call whose return is the caller's |
| `indirect` | a `call`/`jmp` through the GOT slot or through a data word holding the callee's address |
| `ref` | any other instruction whose rip-relative operand resolves to one of those addresses — a pointer being taken, with what is called through it left undecided |

NPXS20001, every import at once (2.1 s wall):

| class | sites |
|---|---|
| call | 72 255 |
| tail | 2 690 |
| indirect | 57 |
| ref | 15 099 |
| **total** | **90 101** over 2032 of 2768 imports |

NPXS20103: 13 077 call, 602 tail, 55 indirect, 4939 ref (0.6 s).

The 57 indirect sites in NPXS20001 are what the class is for: `close`, `read`, `write`, `fcntl`,
`stat`, `ftruncate` and friends called through one function-pointer table at 0xb418b8–0xb41a20 — a
VFS layer — and `malloc`/`free` reached through a six-byte thunk (`jmpq *0x3cae1a(%rip)` at 0x77ef30,
an FDE of its own).

## The cross-checks

1. **By construction.** `tests/orbis-callsites/check.sh` builds a control module with the pinned
   clang and no sysroot, whose counts this file chose: five direct calls, one tail call (`-O2` on a
   body that is one call), two indirect calls (`-fno-plt`, which makes the call read the GOT
   pointer), one import whose address is stored in data and never called, one imported object read
   once. The tool reads 5, 1, 2, 0 and 1 back out. A second control that calls the same function
   twice must report 2, so the first is read and not assumed.
2. **A second implementation.** `llvm-objdump -d` piped through a grep for the PLT entry's address,
   which shares nothing with the tool but the address. Agreement is exact and per entry, not just in
   total: 74 945 direct sites over 2746 entries in NPXS20001 and 13 679 over 1100 in NPXS20103, with
   **0 entries** where the two disagree.
3. **Negative controls.** An import named only in data reports zero sites (`cold` in the control,
   `Need_sceLibcInternal` in libSceIme). A symbol the module does not import fails rather than
   reporting zero. Five mutations of the tool were each shown to fail the test.

## What this does not establish

- ⚠ **A linear disassembler cannot tell code from data.** Data in an executable segment
  desynchronises the stream, and a site inside a region the disassembler got wrong is a false
  positive that nothing here rules out. There is one visible instance: of 90 101 sites in NPXS20001,
  exactly one falls outside every FDE — `xorb 0x312d39(%rip), %dh` at 0x824331, in the 3 MB of text
  past the last FDE — and it is garbage. FDE coverage doubles as a plausibility filter, and 90 100 of
  90 101 sites lie inside the function they are attributed to.
- The `endbr64` branch in the PLT-entry rule is **untested**: no PS4 image has one.
- A pointer read out of a table by an index resolves to no address, so a call through such a table is
  counted at the pointer, not at the call. The report says which is which; it does not claim to have
  found every dynamic call.
- Nothing here says what any of those call sites pass. That is the next tool's job, by running.

## Using it

```sh
source scripts/env.sh
python3 tools/orbis-callsites.py <image> --objdump "$ORBSDK_LLVM_BIN/llvm-objdump" \
        --symbol sceImeFilterText          # or --nid evjOsE18yuI, or --list for every import
```

```
sceImeFilterText  nid evjOsE18yuI  lib libSceIme  mod libSceIme
  plt 0x7f6310  got 0xb34b70  6 site(s): call 6
    call     0xff885   fn_ff5e0 0xff5e0+0x2a5 (0xff5e0..0xff8b3)     callq 0x7f6310
    call     0x1055ad  fn_104f80 0x104f80+0x62d (0x104f80..0x105d26) callq 0x7f6310
    ...
```

⚠ `scripts/env.sh` sets `ORBSDK_LLVM_BIN` without exporting it (and yields silently wrong paths when
sourced by anything but bash — ORB-83), so the disassembler is passed explicitly; an empty variable
is refused rather than turned into `/llvm-objdump`.

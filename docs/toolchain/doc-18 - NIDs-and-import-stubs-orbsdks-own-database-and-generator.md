---
id: doc-18
title: 'NIDs and import stubs: orbsdk''s own database and generator'
type: specification
created_date: '2026-09-22 13:18'
updated_date: '2026-09-23 09:54'
---
ORB-12. Written under the clean-room rule (CLAUDE.md) by a fresh agent; what it was given and forbidden
is at the end.

## Outcome

- `nids/`: one YAML file per system module (388 modules, 511 libraries, 39,253 named symbols),
  BSD-2-Clause (`nids/LICENSE`), provenance and ps4libdoc credit in `nids/NOTICE.md` and in every file's
  header.
- `tools/orbis-nids.py`: computes NIDs, verifies the algorithm against ps4libdoc, builds the database,
  generates the import stubs, and reads, checks and compares import tables. `tools/nids/` holds its
  modules (NID, SCE ELF reader, database I/O, argument counts).
- `tools/orbis-nids-bootstrap.sh`: re-creates `nids/` from scratch (fetches ps4libdoc at pinned commits
  and the console's modules over FTP, then runs the bootstrap).
- `scripts/build-sysroot.sh` copies no `*.so` from the OpenOrbis SDK; it generates 509 import libraries
  from `nids/` into `build/sysroot/usr/lib`.
- Every program built by the tests has the same import tables (modules, libraries, NIDs) as with the
  SDK's stubs; five of seven eboots are byte-identical.
- Since ORB-26 `tools/orbis-elf.py` does the post-link step and takes each import's library and module
  straight from `nids/`. No build runs `create-fself`, and the database is now the only source of that
  mapping.

## The database

`nids/<module>.yaml`, YAML whose scalars are JSON (readable without a YAML library):

```yaml
module: "libSceMouse"
file: "/system/common/lib/libSceMouse.sprx"
firmware: "11.00"
sdk_version: "0x11008001"
version: [1, 1]
source: "ps4libdoc doc@8bff486 and 9.00@a71315e; orbabi@d440cfc; modules from a console over FTP"
libraries:
- library: "libSceMouse"
  version: 1
  exported: 15        # exports of this library on the console
  named: 14           # of which ps4libdoc names; only these are listed
  symbols:
  - {"name": "sceMouseOpen", "nid": "RaqxZIf6DvE", "type": "function", "args": 4, "args_from": "RetroArch/input/drivers/ps4_input.c:102", "sig": "..."}
```

Libraries taken from a variant file carry `file:`. Objects and TLS objects carry `size`.

Totals: 388 modules, 511 libraries, 242,912 exports, 39,253 named (16 %; the unnamed are mostly WebKit,
Mono and system-internal C++). For the libraries programs here use:

| module | library | exported | named | functions with a count |
|---|---|---|---|---|
| libkernel | libkernel | 1027 | 1009 | 490 of 1004 |
| libSceVideoOut | libSceVideoOut | 141 | 131 | 11 of 131 |
| libSceGnmDriver | libSceGnmDriver | 238 | 205 | 14 of 205 |
| libSceSysmodule | libSceSysmodule | 17 | 16 | 5 of 16 |
| libSceRandom | libSceRandom | 1 | 1 | 0 of 1 |
| libSceNet | libSceNet | 217 | 216 | 35 of 208 |
| libScePad | libScePad | 94 | 87 | 16 of 87 |
| libSceUserService | libSceUserService | 422 | 417 | 9 of 417 |
| libSceSystemService | libSceSystemService | 82 | 78 | 7 of 78 |
| libSceAudioOut | libSceAudioOut | 66 | 66 | 11 of 66 |
| libSceImeDialog | libSceImeDialog | 15 | 15 | 2 of 15 |
| libSceCommonDialog | libSceCommonDialog | 28 | 17 | 0 of 16 |
| libSceKeyboard | libSceKeyboard | 22 | 16 | 16 of 16 |
| libSceMouse | libSceMouse | 15 | 14 | 4 of 14 (the 4 from consumers) |

Every import of every test program is a named NID of its library in this database
(`orbis-nids.py check`).

## Sources and credit

| what | source | pinned at |
|---|---|---|
| symbol names, first source | [orbabi](https://github.com/orbkit-dev/orbabi), `include/orbis/*.names.h`; decision-34 | `orbabi.lock` |
| symbol names | [ps4libdoc](https://github.com/idc/ps4libdoc) by idc: `known_names.txt` (branch `doc`) and every name in branch `9.00` | doc `8bff486`, 9.00 `a71315e` (both 2022-07-10) |
| NIDs, libraries, modules, symbol types and sizes | the export tables of `/system/common/lib/*.sprx` on a console | firmware 11.00, fetched 2026-09-22 |
| argument counts | C prototypes in `build/sysroot/usr/include` (clang `-ast-dump=json`, parsed as C) | sysroot ABI `9c79a29170b0b8a5` |
| argument counts, second source | one-line `sce*` declarations in the PS4 code (paths matching `ps4` or `orbis`) of RetroArch `38da6be4e1`, OpenGothic `c547b31f`, Tempest `58b40b15`, sonic3air `91ad2f44`, SDL2 `1b154653c`, mesa-ps4 `12aa654213f`, VK-GL-CTS-orbsdk `0ababaf1a` (all on `orbsdk`) | |
| SCE dynamic tags, PT_SCE_* | public descriptions (psdevwiki and similar), confirmed on the console's modules | |

ps4libdoc has no licence. It is used as a source of facts: which name hashes to a NID. Only names whose
NID a console module exports are kept. Credit is recorded in `nids/NOTICE.md` and in the header of every
database file. ps4libdoc names: 42,010 distinct NIDs, 0 collisions (no two names with one NID). The 9.00
branch adds no name that `known_names.txt` lacks.

## The NID algorithm, checked

`tools/nids/nid.py`: `v = u64_le(SHA1(name ‖ 518D64A635DED8C1E6B039B1C3E55230)[0:8])`; ten 6-bit digits
from the top (`v >> 58`, `v >> 52`, …, `v >> 4`), then the low 4 bits shifted left by 2, in the alphabet
`A–Z a–z 0–9 + -`.

`orbis-nids.py verify` against ps4libdoc 9.00, every JSON file, every entry with a name: **98,011 agree,
0 disagree** (`id`, `hex_id` and `encoded_id` all compared). The first check, on
`abi/measure/libkernel-exports.json`: 1,377 agree, 0 disagree. (That file is ps4libdoc's older libkernel
table; `nids/libkernel.yaml` is the measured one for this firmware.)

## The console

GoldHEN FTP on 192.168.50.231:2121. ⚠ The FTP server decrypts SELFs on download, so every `.sprx`
arrives as a plain ELF (magic `7f 45 4c 46`).

**Firmware 11.00.** Read from the module parameters (`PT_SCE_MODULEPARAM`, type `0x61000002`; a u32 at
offset 16 is the SDK version): libkernel and 387 of 413 modules in `/system/common/lib` carry
`0x11008001`; 18 carry `0x11000000`, the rest are older (`0x03000000` ×2, `0x07000000` ×2, `0x07500000`
×2, `0x09000000`, `0x10000000`). The exact point release (11.00 vs 11.02) is not distinguishable this way.

**Modules.** `/system/common/lib`: 413 `.sprx`, 401 distinct module names (`DT_SCE_MODULE_INFO`), 388 of
them with at least one export ps4libdoc names. `/system/priv/lib`: 23 `.sprx` (`libmdbg_syscore`,
`libSceAc3Enc`, `libSceAudiodecCpuDts`, `libSceAudiodecCpuDtsHdMa`, `libSceAudiodecCpuLpcm`,
`libSceAudiodReport`, `libSceComposite`, `libSceDipsw`, `libSceDiscMapForVsh`, `libSceDseehx`,
`libSceDtsEnc`, `libSceFsInternalForVsh`, `libSceGnmDriver_sys`, `libSceLoginMgrServer`, `libSceMarlin`,
`libSceNpRemotePlaySessionSignaling`, `libSceS3da`, `libSceSdma`, `libSceSulphaDrv`, `libSceVencCore`,
`libSceVencCoreForNeo`, `libSceVisionManager`, `libSceVorbisDec`), the system's own, left out of the
database. The full common list is the set of `file`/`variants` in `nids/*.yaml`.

⚠ **Module names and file names differ in places.** Files sharing a module name: `libkernel` (libkernel,
libkernel_sys, libkernel_web), `libSceGnmDriver` (+ForNeoMode), `libSceWebKit2` (+ForVideoService),
`libSceOrbisCompat` (+ForVideoService), `libSceSsl` (+Ssl2), `libSceJson` (+Json2), `libSceNpManager`
(+libSceNpSns), `libSceFreeType` (Hinter, Ol, OptOl, Ot, SubFunc, and no libSceFreeType.sprx). Files
whose module has another name: libSceAppContent → `libSceAppContentUtil`, libSceCesCs → `libSceCes`,
libSceCompositeExt → `libSceComposite`, libSceNpScoreRanking → `libSceNpScore`, libSceGLSlimClientVSH →
`libSceGLSlimVSH`, libSceGLSlimServerVSH → `libSceSlimGLVSH`, libSceGameCustomDataDialog →
`libGameCustomDataDialog`, libSceNpEulaDialog → `libsceNpEulaDialog`, and the Mono `.dll.sprx` files.
Rule used: a library the file named after the module exports is taken from that file alone (libkernel
from `libkernel.sprx`, not the larger `libkernel_sys.sprx`); any other library from every file of the
module that exports it.

### What the modules' dynamic sections hold

`PT_DYNAMIC` lists ordinary and Sony tags; `PT_SCE_DYNLIBDATA` (`0x61000000`) holds the tables the Sony
tags point into, as offsets from that segment's start (`DT_SCE_STRTAB 0x61000035`, `STRSZ 0x61000037`,
`SYMTAB 0x61000039`, `SYMTABSZ 0x6100003f`, `HASH`, `RELA`, `JMPREL`, …).

| tag | value layout |
|---|---|
| `DT_SCE_MODULE_INFO 0x6100000d`, `DT_SCE_NEEDED_MODULE 0x6100000f` | bits 0–31 name offset, 32–39 minor, 40–47 major, 48–63 module id |
| `DT_SCE_EXPORT_LIB 0x61000013`, `DT_SCE_IMPORT_LIB 0x61000015` | bits 0–31 name offset, 32–47 version, 48–63 library id |
| `DT_SCE_*_LIB_ATTR 0x61000017/0x61000019` | id in 48–63, attributes low (9 on the imports the post-link step writes) |
| `DT_SONAME`, `DT_NEEDED` | present too: modules carry `DT_SONAME <module file>.prx`; programs `DT_NEEDED <module>.prx` |

Every dynamic symbol is named `<NID>#<library id>#<module id>`, the ids in the same base64 alphabet
(`B` = 1). A module exports each NID in one or more of its libraries: libkernel.sprx exports 1,053
distinct NIDs over 23 libraries; 262 of them in more than one (e.g. `pthread_create`, `mmap`, `write` in
both `libkernel` and `libScePosix`).

## Argument counts

`args` is the number of fixed parameters, `variadic: true` for `...`, `args_from` the source, `sig` its
type. Sources, in order: a prototype in a sysroot header (`sysroot:<path>`), a one-line declaration in a
consumer's PS4 code (`<repo>/<path>:<line>`). ⚠ An unprototyped C declaration
(`void sceMouseOpen();`, clang's FunctionNoProtoType) counts as nothing, never as 0; only `f(void)` is 0.
A consumer's prototype therefore wins over an SDK placeholder; if two prototyped sources disagreed, both
counts would be kept (`args: [a, b]`, `args_conflict: true`).

- 650 sysroot headers parsed one at a time as C; a header that fails alone is retried after
  `<stddef.h> <stdint.h> <stdbool.h> <sys/types.h>` (many SDK headers use `size_t`/`bool` without
  including them), and if it still fails, the declarations clang did parse are used, invalid ones
  dropped. 81 headers had errors either way (mostly C++-only: liborbis's own, SDL's test and GL extension
  headers; of the SDK's: `orbis/Font.h`, `FontFt.h`, `JpegEnc.h`, `LibcInternal.h`, `SysCore.h`,
  `Usbd.h`, `libc.h`, `libmonovm.h`). 13,523 functions declared.
- Consumer declarations: 5 functions (`sceMouseInit/Open/Close/Read` in RetroArch and Tempest,
  `sceKernelGetProcessTime` in SDL2). ⚠ Paths are limited to PS4 code because RetroArch also carries PSP
  and Vita code declaring `sce*` functions of the same names with other signatures.
- **Result: 2,907 of 33,414 functions have a count (2,903 from sysroot headers, 4 from consumers);
  30,507 are `unknown`; 0 conflicts.**

## The stubs

`orbis-nids.py stubs` writes one `<library>.so` per library (`-lSceVideoOut` finds `libSceVideoOut.so`),
assembled by the pinned clang and linked by ld.lld, `-shared -soname <library>.so --hash-style=sysv`:

- a function is 11 bytes, `movabs $<NID as a 64-bit value>, %rax; ret` (`48 b8 <8 bytes> c3`). Never run;
  the NID in the code lets a disassembly name what a stub stands for, and it returns nonzero.
- an object is `.data`, a TLS object `.tbss`, each zero-filled at the size the console exports (8 where
  that is 0).
- SONAME = the library's file name. For the 384 libraries named after their module (every library any
  test program uses) that is the Sony module name. For the 126 that live in a module of another name
  (`libScePosix`, `libkernel_unity`, `libSceOpenPsId` in `libkernel`; `libSceNpSns` in `libSceNpManager`,
  …) it cannot be: see below.
- ⚠ **`libc` — the `libc` module's own library — is not generated** (`--exclude libc`): `-lc` is
  orbsdk's `libc.a` (musl's, before ORB-18/ORB-58), and a `libc.so` beside it would be found first. The
  first attempt did exactly that and the smoke test failed to link (`__errno_location`, `realpath`,
  `glob` undefined). `build-sysroot.sh` now refuses any `<x>.so` that would shadow an installed `<x>.a`.

Generated: 509 import libraries. SDK stub file names with no generated counterpart (names only, by
`ls`): `libkernel_sys` (a module file, not a library), `libSceFreeTypeHinter`, `libSceFreeTypeOptOl`,
`libSceFreeTypeSubFunc` (files of module `libSceFreeType`, whose library is `libSceFreeType`),
`MonoCairo`, `MonoDynamicInterpreter`, `ScePlayStationHighLevelUI2`,
`ScePlayStationHighLevelUI2Platform`, `SMDiagnostics` (not on this firmware's common/lib). No consumer
links any of them.

## Measurements: import tables before and after

Built in the worktree with `ORBSDK_WORK=~/.cache/orbsdk-wt-orb-12`, first on the unchanged tree (SDK
stubs, create-fself on the SDK's `lib/`), then with generated stubs and create-fself on the sysroot's.
`orbis-nids.py compare` compares `DT_NEEDED`, `SCE_NEEDED_MODULE` and the set of (module, library, NID,
type) imports:

| program | modules | imports | import tables | eboot bytes |
|---|---|---|---|---|
| g1-smoke `g1smoke.oelf` | libkernel libSceRandom libSceSysmodule | 115 | same | identical |
| g1-smoke module `g1mod.oelf` / `.prx` | libkernel | 41 | same | identical |
| examples `hello.oelf` | libkernel | 76 | same | differ: the program embeds its build time |
| examples `triangle.oelf` | libkernel libSceGnmDriver libSceVideoOut | 143 | same | identical |
| OpenGothic `Gothic2Notr.oelf` | 10: libkernel libSceAudioOut libSceCommonDialog libSceGnmDriver libSceImeDialog libSceKeyboard libSceMouse libSceSysmodule libSceUserService libSceVideoOut | 174 | same | identical |
| sonic3air `Sonic3AIR.oelf` | 9: libkernel libSceAudioOut libSceGnmDriver libSceNet libScePad libSceSysmodule libSceSystemService libSceUserService libSceVideoOut | 184 | same | identical |
| VK-GL-CTS `deqp-vk.oelf` (cases-smoke) | libkernel libSceGnmDriver libSceRandom libSceSysmodule libSceVideoOut | 151 | same | differ: see below |

`orbis-nids.py check` passes on all of them, before and after: every imported NID is exported by the
imported library on firmware 11.00. The ELFs the linker writes are byte-identical too (`g1smoke.elf`,
`g1mod.elf`, `triangle`), so the stubs change nothing but where the import facts come from. The final
run, from commit `4cca388` plus the draft, repeated the comparison with the deployed packages: all seven
import tables the same as the baseline; `check` ok on all; eboots of g1-smoke (and g1mod.prx), triangle,
OpenGothic and sonic3air byte-identical to the baseline.

deqp-vk: its import tables are the same, but its code is not byte-identical to the baseline — some
glslang functions sit in another order in `.text`. Two later full rebuilds with the generated stubs (after
two sysroot rebuilds) are byte-identical to each other, so the order is stable now; why the baseline
build differs was not established. The baseline build finished in about 15 seconds in a fresh work
directory, which suggests it did not compile what the later ones did. Imports, the only thing the stubs
can change, are identical.

## The tool this replaced, and the trap it left behind (create-fself)

⚠ **The shape of the defect is worth remembering even though the tool is gone: a post-link tool that
resolves a symbol's library by *opening files on a search path* can silently read a different SDK's stubs
than the program was linked against, and no output says which it used.** Every eboot's library assignment
came from the SDK's stubs at create-fself time, whatever the program was linked against. ORB-26 closed
this by removal: `orbis-elf` has no stub search path. The library and module of every import come from
the database passed with `--nids`, and a library two databases place differently is refused outright
rather than resolved by order (decision-23). RetroArch's three entry points — `Makefile.orbis`,
`ps4/build-core.sh` and `ps4/build-cores.sh` — moved to `orbis-elf` with the `-shared` change
(decision-24). `bin/orbis-create-fself`, which pointed the old tool's `OO_PS4_TOOLCHAIN` at the sysroot,
survives in a checkout for one purpose and is deleted from the release by `scripts/package-sdk.sh`: it is
the reference side of the byte comparison in `tests/orbis-elf/check.sh` section 11, the guard that
catches `orbis-elf` drifting. That section compares the **`-pie` control** module rather than the
`-shared` one this SDK builds, because what ORB-62 changed is the link and not the tool.

The measurements that established the behaviour, by black-box experiment with hand-made stubs and a
minimal program (orbsdk's crt1.o and orbis.ld), read back with readoelf:

| # | input | create-fself wrote |
|---|---|---|
| A | stub SONAME `libkernel.so` | `DT_NEEDED libkernel.prx`, `SCE_NEEDED_MODULE libkernel`, `SCE_IMPORT_LIB libkernel`, symbols `<NID>#B#B` |
| B | same stub, no SONAME, file `libkernel.so` | the same: only the `DT_NEEDED` string matters |
| C | `libkernel.so` + `libSceNet.so` stubs, `scePthreadCreate` put in libSceNet | with the SDK's `lib/` on its path: `scePthreadCreate` imported from **libkernel**; with only these stubs: from **libSceNet** |
| D | no `libkernel.so` anywhere | fails: `open /libkernel.so` — libkernel is opened whatever the program needs |
| E | `DT_NEEDED libSceFoo.so` (a name it cannot know) | module `libSceFoo`, library `libSceFoo`, `DT_NEEDED libSceFoo.prx` |
| F | `DT_NEEDED libScePosix.so` | library `libScePosix` in module **libkernel** (`#C#B`); only `DT_NEEDED libkernel.prx` |
| G | `DT_NEEDED libkernel.prx` / `libSceNet.sprx` / `libkernel` | fails: it opens the named file literally |
| H | one stub with symbol versions (`libkernel`, `libScePosix` nodes) | versions ignored; both symbols from `libkernel` |

So create-fself took the **library** name from the `DT_NEEDED` string (less `.so`) and the **module** from
its own dictionary of library → module, which returned the name itself for one it did not know (E) and the
owning module for one it did (F); it assigned each symbol to a library by opening the `DT_NEEDED` files
and finding the first that defines it, `$OO_PS4_TOOLCHAIN/lib` before `-library-path` (C).

That model dictated the stubs' SONAMEs, and still does, because the SONAME is what the linker writes into
`DT_NEEDED`. For a library named after its module (all 14 the test programs import) the SONAME is the
module name, which is the only thing the dictionary could return unchanged; proof on the built eboots
(`Sonic3AIR.oelf`, the widest program):

```
llvm-readelf -d Sonic3AIR.elf (as linked):   NEEDED libSceSysmodule.so libSceNet.so libSceAudioOut.so
  libSceUserService.so libScePad.so libSceSystemService.so libSceVideoOut.so libSceGnmDriver.so libkernel.so
readoelf --dynamic Sonic3AIR.oelf:
  (NEEDED) libkernel.prx libSceNet.prx libSceAudioOut.prx libSceUserService.prx libScePad.prx
           libSceSystemService.prx libSceVideoOut.prx libSceGnmDriver.prx libSceSysmodule.prx
  (SCE_NEEDED_MODULE) libkernel libSceNet libSceAudioOut libSceUserService libScePad
           libSceSystemService libSceVideoOut libSceGnmDriver libSceSysmodule
```

For the 126 libraries in a module of another name the library name must be the `DT_NEEDED` string, so the
SONAME is the library's. ⚠ Setting such a stub's SONAME to its module would import every symbol from the
module's main library, which is wrong for a NID only the other library exports (e.g.
`sceKernelGetOpenPsId`, only in `libSceOpenPsId`). Instead the result is checked: `orbis-nids.py check`
verifies, for every import of a SELF, that the library belongs to the needed module the database names,
that the NID is exported by that library, and that `DT_NEEDED` is exactly the needed modules. Tested with
a program importing `sceKernelGetOpenPsId` through `-lSceOpenPsId`: `libSceOpenPsId` in module
`libkernel`, `DT_NEEDED libkernel.prx`, check ok.

## Clean room

**Given:** the task statement; the NID algorithm as a fact (SHA-1 of name + 16-byte suffix, first 8
bytes, byte-swapped, 11 characters of Sony's base64); the facts that the SDK stubs have no SONAME and no
NIDs and that create-fself applies NIDs and fills module tables from its own dictionary; permission to use
ps4libdoc, the console's modules, public documentation of the SCE dynamic tags, and the output of
create-fself and readoelf run on ELFs built here or already built by the main checkout.

**Forbidden, and not opened:** the SDK's import stubs `~/.local/opt/openorbis/lib/*.so` and every copy
(`build/sysroot/usr/lib/*.so` of any checkout, `../orbis-compat`, `../orbis-porting-kit`); only their file
names were listed with `ls`. OpenOrbis's `orbis-lib-gen` and any OpenOrbis source that generates stubs or
computes NIDs; create-fself's source. NID/stub tooling in `../orbis-compat` and `../orbis-porting-kit`;
`docs/review-2026-09-20.md` and `docs/survey-2026-09-20.md`.

**Where the line was close** (each stated, none worked around):

1. While probing create-fself (experiment C) it was run once with the SDK's `lib/` still on its search
   path. Its output then showed that the SDK's `libkernel.so` defines `scePthreadCreate`, a fact about the
   stubs' contents learnt from a tool's output. Nothing was taken from it; the database comes from the
   console.
2. The baseline eboots (built with the SDK stubs, before the switch) were read with readoelf and with
   `orbis-nids.py imports`. That is the comparison the task asks for.
3. The argument counts come from the sysroot's headers, which merge the OpenOrbis SDK's `include/`.
   Headers are not stubs or NID tooling; the coordinator directed this source.
4. `abi/measure/libkernel-exports.json` (ps4libdoc data already in this repository) was the first NID
   check, before the 9.00 branch was fetched.

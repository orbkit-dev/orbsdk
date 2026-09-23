---
id: decision-23
title: 'An eboot publishes an export library, and a module binds to it'
date: '2026-09-23 05:50'
status: accepted
---
## Context

Every `.prx` orbsdk builds links a private copy of the C library. That is why a module's
thread-locals land in the executable's static TLS block (ORB-62): a minimal module has 153 `%fs:`
relative accesses and no TLS relocations at all, so its locals are local-exec, harmless when the two
layouts coincide and fatal when they do not — RetroArch's frontend has `PT_TLS` 0x2370 and a core has
less, and `_ThreadRuneLocale` reads back as 0x1c1. It is also why a module has a heap of its own, which
decision-19 says it should not.

The repair everybody wants is the obvious one: let the module import the host's `malloc`, `locale` and
`stdio` instead of linking them. That was blocked on a fact measured with the predecessor SDK's
`readoelf` and recorded in doc-22 section 4:

| image | defined symbols | export library |
|---|---|---|
| `g1smoke.oelf`, an executable | **0** | **none** |
| `g1mod.oelf`, a module | 1437 | `g1mod` |

`create-fself` publishes an export library for a `.prx` and none for an eboot, so **nothing a module
imports can bind to the program that loaded it.** The information was not missing: the input
`g1smoke.elf`'s own `.dynsym` carries 31 defined GLOBAL or WEAK entries — `clock_gettime`,
`pthread_create`, `open`, `stat`, `lstat`, `rename`, `sysconf` and the whole `tc*` family, orbsdk's
overrides, exported because they must preempt libkernel's — and the tool discards all 31 for this ELF
type. That is what made ORB-26 a prerequisite rather than a winter project, and what ORB-62 and ORB-28
were waiting for.

`tools/orbis-elf.py` can write the table (ORB-26). Two questions were left, and only hardware could
answer them: whether an `ET_SCE_EXEC_ASLR` image carrying `DT_SCE_EXPORT_LIB` loads at all — no eboot
has ever had one — and whether the loader resolves a module's import against it.

## Decision

**An eboot may publish an export library, the published set is an explicit list, and the module a
consumer must name comes from a NID database emitted by the build that published it.**

Measured on the console on 2026-09-23, package
`g1smoke-ORBS00007-hostexport-0749-20260923.pkg`:

```
hostexport  bound 3/3 (function and object); add(40,2)=0x5a5a2a datum=0xbadf00d; unload rc 0x0
```

Three answers in one run. The eboot with `DT_SCE_EXPORT_LIB` loads and every other line of the smoke
test is unchanged. The loader binds a module's import to the executable's export. And it does so for
**both** relocation kinds, which are separate code in any loader: on the host, `g1probe.oelf` reaches
the function through `r_info` type 7 `R_X86_64_JUMP_SLOT` in jmprel at 0xc8018 and the object through
type 6 `R_X86_64_GLOB_DAT` in rela at 0xc4008, so the magic numbers coming back prove the PLT patch
and the GOT patch both happened.

Three parts of the mechanism, each chosen against an alternative:

1. **The published set is an explicit list, never "whatever `.dynsym` holds".** `--export` and
   `--export-list` name symbols; a name the image does not define is a hard error. `--export-all`
   exists because it is a module's historical default and byte-equivalence with the predecessor needs
   it, but an executable never takes it implicitly. The reason is not tidiness: what an eboot exports
   is an ABI its modules are built against, and an ABI that changes whenever the linker's idea of
   `.dynsym` changes is not one.
2. **The consumer's module name comes from a database, not from a flag.** An import needs a library
   name, a library id and a module name; for a Sony library the module is a fact in `nids/`, and an
   eboot's own export library is in no database because no console ever shipped it. `orbis-elf build
   --emit-import-db <dir>` writes that fact **as a by-product of the command that wrote the export
   table**, in `nids/` format, and `--nids` is repeatable so a consumer reads `nids/` and the local
   one. A flag on the importing build was rejected because it can drift from the export list; a
   by-product cannot describe a different set from the one published.
3. **AC5 generalises rather than weakens.** The rule stays "a library's module is a fact in a
   database, never a flag and never a name pattern". A library two databases place is refused outright
   — `library libkernel is in two databases: <nids/> puts it in libkernel and <dir> puts it in
   notlibkernel` — so a local database cannot move `libkernel`. There is a control for it in
   `tests/orbis-elf/check.sh`.

The stub a consumer links against comes from `orbis-nids.py stubs`, the same generator that makes the
509 Sony ones, so both sides' NIDs are computed from one list of names by one piece of code. The
library is named `libg1smokehost` and not `g1smokehost` because the generator writes `<library>.so`,
which is what `DT_SONAME` and `DT_NEEDED` carry and what `-l` prefixes — the same shape as every
library in `nids/`, with no special case anywhere.

## Consequences

- **ORB-62 and ORB-28 are unblocked, and they are now the same piece of work.** A module that imports
  the host's `malloc`, `locale` and `stdio` has no static TLS to collide with and no heap of its own.
  The 31 names in doc-22 section 4 are the first `--export-list` worth trying; what else belongs in it
  is ORB-62's question, not this decision's.
- **What an eboot exports is an ABI.** A module built against version *n* of the list and loaded by
  version *n+1* binds by NID, so removing or renaming an exported symbol breaks it silently rather
  than loudly. The explicit list is what makes that reviewable — the set is in a file in the tree, not
  a side effect of a link.
- The risk that was worth naming is spent: showing the loader an eboot with an export library cost one
  console run and changed nothing else. Measured, the table is 0x80 bytes of `PT_SCE_DYNLIBDATA`
  content and **not one byte of any loadable segment**; two program headers move as a consequence
  (doc-22 section 10).
- Built without an export list, the eboot is still byte-identical to what `create-fself` wrote, so
  nothing already on the console is affected by the capability existing.
- **What would reverse this**: the loader refusing a larger table, or binding by NID turning out to
  ignore the library id — both of which would show up as an unbound symbol rather than as a wrong
  answer, because a NID collision is what the 11-character hash is chosen against. Nothing measured on
  2026-09-23 points that way.
- `DT_NEEDED` records `g1smoke.prx` for an executable, from the same uniform rule every needed module
  gets, and the loader accepted it. The name it matches on is `g1smoke` in `DT_SCE_NEEDED_MODULE`; the
  `.prx` suffix is conventional, as it is for Sony modules whose files are `.sprx`.

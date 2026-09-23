---
id: doc-3
title: 'M5: what clang''s FreeBSD driver actually adds at 22.1.8'
type: specification
created_date: '2026-09-20 21:55'
updated_date: '2026-09-23 09:46'
---
Measured 2026-09-20 with `clang -###` at the pinned LLVM 22.1.8 and re-measured 2026-09-23, not read
from source. ORB-8, M5. Feeds decision-5 (the config file) and ORB-17 (the triple).

## What the driver adds for `x86_64-unknown-freebsd11`

Link line, with `--sysroot` set and nothing else:

    --eh-frame-hdr
    -dynamic-linker /libexec/ld-elf.so.1
    --hash-style=both
    --enable-new-dtags
    crt1.o crti.o crtbegin.o  ...  crtend.o crtn.o     (from <sysroot>/usr/lib)
    -L<sysroot>/usr/lib
    -lgcc --as-needed -lgcc_s --no-as-needed -lc -lgcc --as-needed -lgcc_s --no-as-needed

`-fuse-ld=lld` is honoured and resolves to the `ld.lld` beside the driver.

⚠ `-lgcc -lgcc_s` is emitted **even under `--rtlib=compiler-rt`**. On a target with no libgcc that
would be a link error — except that it is moot here, see below.

## What `-nostdlib` drops, and what it does not

This link line uses `-nostdlib`, and has since the predecessor toolchain. Under it the driver
contributes no crt objects and no libraries, so its choices about `crt1.o`, `-lgcc` and the FreeBSD
library path are irrelevant: the config file supplies the crt, the libraries and the linker script
(doc-16).

⚠ **`-nostdlib` drops the objects and the libraries and nothing else. The linker flags all survive.**
Measured 2026-09-23 — `clang --target=x86_64-unknown-freebsd11 --sysroot=sr -nostdlib -pie -###`
still emits `--eh-frame-hdr -dynamic-linker /libexec/ld-elf.so.1 --hash-style=both
--enable-new-dtags`. An earlier version of this document said `-nostdlib` drops the driver's
`--eh-frame-hdr` and that the config file therefore has to supply it. It does not; the config file's
`$-Wl,--eh-frame-hdr` is a harmless duplicate, and nothing breaks if it is removed.

| flag | reaches lld under `-nostdlib` | does the config file need it? |
|---|---|---|
| `--eh-frame-hdr` | yes | no, and it passes it anyway |
| `--hash-style=both`, `--enable-new-dtags` | yes | no — neither is meaningful to this loader |
| `-dynamic-linker` | yes | no — Sony's loader is not `ld-elf.so.1`. This is where an executable's `PT_INTERP /libexec/ld-elf.so.1` comes from, which is why the crt carries no `.interp` of its own (doc-19) and why a `-shared` module has none at all (doc-15) |

## The correction: there is no `.ctors` problem here

An earlier version of decision-5 and of `plan.md` said `-fuse-init-array` must be passed explicitly
because clang's FreeBSD driver defaults to `.ctors` below FreeBSD 12. **That is not true at 22.1.8.**
Measured directly on a translation unit with a `constructor` attribute:

    --target=x86_64-unknown-freebsd11   ->   .section .init_array,"aw",@init_array
    --target=x86_64-unknown-freebsd12   ->   .section .init_array,"aw",@init_array

Both emit `.init_array`. The claim came from older sources and is withdrawn in both places. The flag
stays in the config file for explicitness — it costs nothing and it states the intent — but it is
not load-bearing, and a future reader should not go looking for a `.ctors` problem that is not there.

This matters beyond the flag itself: the predecessor tree's `crtlib.o` defect was about
`__init_array_start`/`__init_array_end` becoming ordinary `.bss` objects under clang 18's `-fcommon`
change, so `.init_array` handling on this platform already has one real historical bug attached to
it. Confusing that with a `.ctors` default would send someone down the wrong path.

## Not measured

`-static-pie` produced no distinguishing output in the probe used and was not pursued; the link line
here is `-pie` with an explicit linker script (`-shared` for a module since ORB-62), so the driver's
static-pie handling is not on the path.

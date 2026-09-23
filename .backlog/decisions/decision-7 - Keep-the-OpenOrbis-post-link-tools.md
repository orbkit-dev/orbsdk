---
id: decision-7
title: Keep the OpenOrbis post-link tools
date: '2026-09-20 21:12'
status: superseded
---

## ⚠ Superseded for the three Go tools, 2026-09-23

**`tools/orbis-elf.py` replaces `create-fself`, `create-gp4` and `readoelf`** (ORB-26, doc-22,
[[decision-23]]): it writes an `.oelf` and a fake-signed SELF byte-identical to what `create-fself`
wrote, emits the `.gp4`, and dumps an image. `scripts/package-sdk.sh` skips the three Go binaries by
name and deletes the wrapper, so no GPL-3.0 object ships and the redistribution obligation this decision
was written to answer ends by the files not travelling.

One wrapper survives in a checkout and nowhere else: `toolchain/orbis-create-fself`, because
`tests/orbis-elf/check.sh` byte-compares `orbis-elf`'s output against `create-fself`'s, and that
comparison is the only guard against `orbis-elf` drifting from the shapes doc-22 measured.

⚠ And replacing them stopped being optional, which is the part this decision got **wrong** rather than
merely out of date. `create-fself` published an export library for a `.prx` and none for an eboot, so
nothing a module imported could bind to the program that loaded it — and since ORB-62 a module is linked
`-shared`, which `create-fself` cannot post-process at all ([[decision-24]]).

What stands: `PkgTool.Core` stays — it is LibOrbisPkg, LGPL-3.0, correctly noticed upstream, and orbsdk
runs it rather than linking it. So does the reasoning below about GPL not reaching a tool's output.

## Context

The post-link path uses OpenOrbis's Go tools — `create-fself`, `create-gp4`, `readoelf` — and
Microsoft's `PkgTool.Core`. `create-fself` is GPL-3.0. `LICENSING.md` treats this carefully and
reaches the right conclusion in one place and stops short in another.

The right conclusion: the GPL does not reach the output of a tool. Compiling with a GPL compiler does
not make the binary GPL, and signing with a GPL signer does not make the package GPL.

Where it stops short: we redistribute a pruned copy of the OpenOrbis release inside our bundle, and
GPL-3 permits that only with the source or a written offer. We ship a pointer to a repository, and
`LICENSING.md` §5.3 correctly identifies that a pointer is not an offer.

Separately, `create-fself` implements the NID algorithm — `SHA1(name + <16-byte salt>)`, first 8
bytes byte-swapped, Sony base64, 11 characters — which is public and which we reimplement anyway for
our own stub generator.

## Decision

Keep the OpenOrbis post-link tools. Vendor their source tarballs into the SDK release so the
redistribution obligation is met by an actual offer rather than a link.

Replacing them is optional, not a prerequisite (ORB-26).

## Consequences

- No work is required now to be compliant beyond vendoring the sources, which is mechanical.
- After [[decision-1]] reaches a sysroot we no longer redistribute their tarball at all, and the
  obligation narrows to the tools alone.
- The `.NET` dependency of `PkgTool.Core` stays, with its consequences: Rosetta 2 on Apple silicon,
  and an OpenSSL 1.1 search list on Linux that downloads a `.deb` at build time. That is the tool's
  debt, not ours, and it is not worth a rewrite by itself.
- A clean-room `orbis-elf` remains attractive for a different reason — dropping a Go toolchain from
  the build, and ending the situation where the macOS binary is named `create-fself-macos` so that
  searching only the Linux name silently produced no eboot at all.

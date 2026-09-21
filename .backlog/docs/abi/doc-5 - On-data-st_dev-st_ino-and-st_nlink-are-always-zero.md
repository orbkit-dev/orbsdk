---
id: doc-5
title: 'On /data, st_dev, st_ino and st_nlink are always zero'
type: specification
created_date: '2026-09-21 08:27'
---

Measured on hardware 2026-09-21, tests/g1-smoke variant B, two runs, identical output. The
measurement reads the raw buffer libkernel's `stat` fills, so it does not depend on any header.

## The measurement

The buffer is pre-filled with `0xAA`, a pattern the kernel would not write, then handed to `stat`.
First 32 bytes, for a freshly written 4096-byte file under `/data`:

    0x00  00 00 00 00   st_dev    0
    0x04  00 00 00 00   st_ino    0
    0x08  a4 81         st_mode   0100644      correct
    0x0a  00 00         st_nlink  0
    0x0c  00 00 00 00   st_uid    0
    0x10  00 00 00 00   st_gid    0
    0x14  00 00 00 00   st_rdev   0
    0x18  1e ea b0 6a   st_atim   1789979166   2026-09-21, correct

`/data` itself reports mode `040777` and a directory created by the test reports `040755`. **Both
report st_nlink 0**, and a directory on any filesystem that counts links has at least 2.

No `0xAA` survives anywhere in the 32 bytes, so the kernel writes every one of them. The zeros are
written, not left over.

## What this settles

**The layout was right.** `st_mode` at 0x08 is correct for a file and two directories, and `st_atim`
at 0x18 is a plausible timestamp. The 16 bytes between them only add up one way — mode u16, nlink
u16, uid u32, gid u32, rdev u32 — which is FreeBSD 9's order. So st_nlink really is at 0x0a, the
offset table in `abi/orbis_abi.h` was correct, and narrowing mode_t (sysroot/headers/bits/alltypes.h)
put every field in the right place. What looked like a layout bug for three runs was a correct read
of a zero.

**The filesystem does not report file identity.** st_dev, st_ino and st_nlink are zero for
everything measured. Only `/data` was measured; `/app0`, `/system` and other mounts may behave
differently and must be measured before anything is assumed about them.

## Why this matters for ports

The pair `(st_dev, st_ino)` is how POSIX code decides whether two paths are the same file. On `/data`
that pair is `(0, 0)` for every file, so every such check answers "yes, same file", silently.

- **`std::filesystem::equivalent(a, b)` returns true for any two files.**
- **Directory walkers with cycle detection** — `nftw` with `FTW_PHYS` off, a
  `recursive_directory_iterator` following symlinks, most hand-written tree walkers — keep a set of
  visited `(dev, ino)` pairs. The second directory they enter looks already visited.
- **Deduplication and hard-link detection** — archivers, asset caches, build systems, git's index —
  collapse every file into one.
- **`st_nlink == 0` is how some code recognises an unlinked file.** Everything on `/data` looks
  unlinked.

None of the existing ports has hit this, for the same reason st_nlink went unnoticed: nothing read
these fields. Any port that does will fail in a way that looks like a logic bug in the port, far from
here.

## What to do about it

Nothing in the SDK yet, deliberately. The honest options, when a port first needs one:

1. **Synthesise an identity** — a stable hash of the canonical absolute path as st_ino, in the C
   library's stat. Makes `equivalent` and cycle detection work for everything except hard links,
   which this filesystem apparently does not count anyway. Belongs in the libc (decision-4), not in
   an interposer, which is the lesson of the stat interposers this project just removed.
2. **Leave it zero and patch the consumer.** Right for a single port, wrong as a platform answer.

Do not synthesise st_nlink. Inventing a link count is a lie about the filesystem that would mislead
anything trying to measure it — including the next person reading this.

## Open

- Does `/app0`, the package's own read-only mount, report identity? It is a different filesystem.
- Does `fstat` on an open descriptor report the same zeros as `stat` on the path?
- Does libkernel expose any other identity — a file id from an sce API — that could back option 1
  honestly rather than by hashing a path?

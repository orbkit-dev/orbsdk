---
id: doc-5
title: 'On /data, st_dev, st_ino and st_nlink are zero, and st_atime is stale'
type: specification
created_date: '2026-09-21 08:27'
updated_date: '2026-09-23 13:53'
---
**On `/data`, `st_dev`, `st_ino` and `st_nlink` are zero for every file and directory.** The layout is
right; the zeros are the filesystem's. `(st_dev, st_ino)` therefore cannot identify a file, and POSIX
code that uses it to answer "are these the same file?" gets "yes" — silently.

Measured on hardware 2026-09-21, `tests/g1-smoke`, two runs with identical output
(`abi/measure/g1-smoke-freebsd11-2026-09-21.klog` and `g1-smoke-measure-2026-09-21.klog`, lines
`raw file`, `raw dir`, `raw newdir`). The probe reads the raw buffer libkernel's `stat` fills, so it
depends on no header.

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

No `0xAA` survives in the 32 bytes, so the kernel writes every one of them. The zeros are written,
not left over.

## What this settles

**The layout was right.** `st_mode` at 0x08 is correct for a file and two directories, `st_atim` at 0x18
is a plausible timestamp, and the 16 bytes they bracket add up only one way — mode u16, nlink u16, uid
u32, gid u32, rdev u32 — FreeBSD 9's order. So `st_nlink` really is at 0x0a and the offset table in
`abi/orbis_abi.h` was correct. ⚠ What looked like a layout bug for three runs was a correct read of a
zero. (The header side was a narrowed musl `mode_t` then; since ORB-58 it is FreeBSD 11's own 16-bit
`__mode_t`, unpatched, asserted by `abi/check.sh`.)

**The filesystem does not report file identity.** Only `/data` was measured. `/app0`, `/system` and
other mounts may behave differently and must be measured before anything is assumed about them.

## Why this matters for ports

`(st_dev, st_ino)` is `(0, 0)` for every file on `/data`, so every "same file?" check answers yes:

- **`std::filesystem::equivalent(a, b)` returns true for any two files.**
- **Directory walkers with cycle detection** — `nftw` with `FTW_PHYS` off, a
  `recursive_directory_iterator` following symlinks, most hand-written tree walkers — keep a set of
  visited `(dev, ino)` pairs. The second directory they enter looks already visited.
- **Deduplication and hard-link detection** — archivers, asset caches, build systems, git's index —
  collapse every file into one.
- **`st_nlink == 0` is how some code recognises an unlinked file.** Everything on `/data` looks
  unlinked.

No existing port has hit this, for the same reason `st_nlink` went unnoticed: nothing read these fields.
A port that does will fail in a way that looks like a logic bug in the port, far from here.

## And `st_atime` is not an access time either

Measured 2026-09-23 (ORB-81, `tests/g1-smoke`'s `stat.atime`): a file was written, stat'd, left for
1.1 s, read one byte from, and stat'd again.

    before   a=1789979166  m=1790174492  c=1790174492
    after    a=1789979166  m=1790174492  c=1790174492

`st_atime` did not move — and it is **195 326 seconds behind `st_mtime`**, about 54 hours. So it is not a
frozen copy of the write time, which is the usual shape on a filesystem mounted `noatime`; it is a stale
value with no relationship to the file. `st_mtime` and `st_ctime` are correct and track the write.

This is a different failure from the zeros above and worth stating separately: a zero is obviously
missing data, while a plausible-looking timestamp that is wrong gets used. What reads `st_atime`:

- **Least-recently-used caches.** Mesa's shader cache keys its multi-file eviction on it. Since every
  candidate reports the same value, the comparison `sb.st_atime < lru_atime` is false after the first
  entry, and a pass that should collect a tenth of a directory collects one file. ⚠ That path is not
  reached by anything shipped here — RetroArch sets `MESA_DISK_CACHE_DATABASE=1` on purpose — so it is a
  latent consequence rather than an observed one. ORB-81 has the measurement and the correction.
- **Tools that decide staleness by access** — cleaners, temp reapers, "unused asset" scans. They will
  see everything as equally old, or as older than it is.
- **`make`-like rules comparing atime**, though most compare mtime, which is fine here.

⚠ Do not synthesise an access time for the same reason as `st_nlink`: writing one would mean writing on
every read, which this filesystem is evidently not doing on purpose. Code that needs use-ordering should
keep it itself.

## What to do about it

Nothing in the SDK yet, deliberately. The honest options, when a port first needs one:

1. **Synthesise an identity** — a stable hash of the canonical absolute path as `st_ino`, in the C
   library's `stat`. Makes `equivalent` and cycle detection work for everything except hard links,
   which this filesystem apparently does not count anyway. Belongs in the libc (decision-4), not in an
   interposer — the lesson of doc-6.
2. **Leave it zero and patch the consumer.** Right for a single port, wrong as a platform answer.

⚠ Do not synthesise `st_nlink`. Inventing a link count is a lie about the filesystem that would
mislead anything trying to measure it, including the next person reading this.

## Open

- Does `/app0`, the package's own read-only mount, report identity? It is a different filesystem.
- Does `fstat` on an open descriptor report the same zeros as `stat` on the path?
- Does libkernel expose any other identity — a file id from an sce API — that could back option 1
  honestly rather than by hashing a path?

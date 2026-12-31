---
id: decision-16
title: 'One ABI: the kernel''s struct stat, and no narrow/wide split'
date: '2026-09-21 13:55'
status: accepted
---
## Context

orbsdk carried two ABIs that differ in one type. The narrow ABI has a 16-bit `mode_t`, and its
`struct stat` is what the kernel writes (ORB-3, doc-6). The wide ABI has the SDK's 32-bit `mode_t`,
and the overlay's stat interposer translates the kernel's struct into it on every call. Wide existed
for two reasons: to change one thing at a time at gate G1 (libc++ first, then `mode_t`), and to stay
compatible with objects built against the SDK headers. Both reasons are spent. Every orbsdk build
(Mesa, OpenGothic, the smoke test, hello, triangle) runs on narrow on hardware, and the only wide
consumer was the G1 step-4a test title TMPS10022.

## Decision

orbsdk has one ABI: the kernel's `struct stat` with a 16-bit `mode_t`. It has no name. The
narrow/wide split, the `--abi` option, the per-ABI prefixes, sysroots and build directories, and the
stat layout translation are removed. What was `sysroot/headers-narrow` becomes part of
`sysroot/headers`.

## Consequences

- The overlay's `orbis_stat.o` (layout translation) is gone from every orbsdk link. Of its other two
  jobs, `lstat`/`fstatat` became the FreeBSD libc's over libkernel and **path anchoring** survives, in
  `runtime/libc-fixes/src/orbis_paths.cpp` inside `liborbsdk-overrides.a` (doc-6, [[decision-20]]).
  ⚠ This bullet used to name `liborbsdk-transitional.a`, which ORB-58 deleted along with the rest of
  the musl-era translation layer; there is no such archive.
- The members of the SDK's `libc.a` that were compiled with the wide layout and read stat fields
  themselves (realpath, glob, nftw, fdopendir, ttyname_r, tmpnam and others) were wrong in every build,
  narrow and wide alike, and stayed that way until the libc was replaced. ORB-18 replaced it, so that
  cost is paid ([[decision-22]]).
- `abi/check.sh` loses the wide sysroot as a negative control. The header pass keeps its negative
  controls: without the `mode_t` correction it fails on `mode_t`, and without `signal.h` it fails on
  the signal numbers.
- **Reversible by reintroducing the split, and nothing should**: a header that disagrees with the kernel
  needs a translation layer in every consumer.

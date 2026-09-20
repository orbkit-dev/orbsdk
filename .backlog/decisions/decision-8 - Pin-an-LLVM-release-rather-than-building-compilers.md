---
id: decision-8
title: Pin an LLVM release rather than building compilers
date: '2026-09-20 21:12'
status: accepted
---

## Context

devkitPro and VitaSDK both build their own compilers: GCC plus binutils plus newlib tarballs with one
patch each, and a two-stage GCC 15.2 superbuild respectively. They do that because they needed GCC
patches — `--nx-module-name`, the rs6000 `-mrvl` work — for targets GCC did not know.

We have the opposite situation. Clang has had a first-class `x86_64-scei-ps4` OS since 2015, and a
FreeBSD driver that already knows how to lay out a FreeBSD link line. Nothing in our target requires a
compiler patch.

What we do have is version chaos: a prebuilt libc++ from LLVM 11 being compiled by host clang 18
through 23, whatever the machine happens to carry. The `-fcommon` to clang-18 `.bss` change that broke
`crtlib.o` static constructors, the fmt clang-22 workaround and the C++20 shim are all variance from
mixing compiler generations against a frozen runtime.

## Decision

Do not build compilers. Pin an LLVM release per SDK release in a lock file; the installer fetches
LLVM's official tarball, or validates a host LLVM of the same major version.

## Consequences

- Build the runtimes from that pinned source ([[decision-2]]) so compiler and runtime are one
  generation.
- Host tool discovery stops being "whatever `find_program` returns" and becomes a version check with
  a remedy message (`orbis-doctor`, ORB-24).
- LLVM upgrades become a deliberate, dated act with a rebuild behind it, not something that happens
  because somebody ran `brew upgrade`.
- The SDK tarball does not ship LLVM, so it stays small and host-independent where it can.

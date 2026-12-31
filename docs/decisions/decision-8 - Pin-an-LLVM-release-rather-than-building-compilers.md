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

Do not build compilers. **Distribute** one.

Pin an exact LLVM release in `llvm.lock`. The installer fetches the official release assets from
`llvm/llvm-project` by tag and checksum into a cache directory the SDK owns, and the SDK uses that
toolchain regardless of what the host has installed.

The pin has two parts, from the same tag, because they must be one generation:

| part | why |
|---|---|
| the binary toolchain, e.g. `LLVM-22.1.8-macOS-ARM64.tar.xz` | clang, lld and the llvm binutils that build everything |
| the source tarball, e.g. `llvm-project-22.1.8.src.tar.xz` | `runtimes/` — libc++, libc++abi, libunwind and compiler-rt builtins, built from source per [[decision-2]] |

Do not resolve the toolchain from a host package manager, and do not accept "a host LLVM of the same
major" as equivalent. An earlier version of this decision allowed that; it is withdrawn.

## Consequences

- Nobody's package manager is on the critical path. Homebrew's `llvm` formula moves to the next major
  the week it ships and its `llvm@N` formulas are eventually deprecated — `llvm@14` is currently the
  oldest survivor. An Ubuntu series fixes one default for its lifetime and a different one next time.
  Neither is a foundation for a project measured in decades, and picking a version to suit one of them
  only decides which users are inconvenienced.
- The version is therefore chosen on maturity alone, with no distro-default argument in it. See
  `llvm.lock` for the current pin and the dates behind it.
- Cost: one 1.4–1.9 GB download per host, once per pin. The official tarball is monolithic and carries
  mlir, flang, lldb and clang-tools that this project never touches.
- **Escape hatch if that size starts to hurt**: build a trimmed toolchain — clang, lld, `llvm-ar`,
  `llvm-ranlib`, `llvm-objcopy`, `llvm-nm`, `llvm-strip` — and host it ourselves, roughly 200–300 MB.
  That crosses into building a compiler, so it is deliberately not the starting position. It becomes
  attractive at the same moment a binary cache exists (ORB-23), since that is the same hosting.
- Host tool discovery stops being "whatever `find_program` returns" and becomes a version check with a
  remedy message (`orbis-doctor`, ORB-24). An upgrade is a deliberate, dated act with a runtimes rebuild
  behind it, not something that happens because somebody ran `brew upgrade`.
- The SDK tarball itself still does not contain LLVM. The installer fetches it alongside. That keeps
  the artifact that carries *our* work small and separately versioned from the compiler that builds it.
- Windows hosts are covered by the same assets (`clang+llvm-*-pc-windows-msvc`), whenever Windows
  support is attempted.
- **What would reverse this**: a change in the compiler that this target needs and that LLVM does not take.

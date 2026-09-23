# orbsdk — plan

Extracted 2026-09-20 from the architecture review of `orbis-ports`. The review is the argument; this
file is the work. Where the two disagree, the review is the record of reasoning and this file is what
gets done.

**Goal.** Not "professional" — *boring and forkable*. The PlayStation 4 is a FreeBSD cross target to
clang. The SDK is one artifact, rebuildable from public inputs by one CI run. The port catalogue is
somebody else's package manager with a four-line triplet. The only novel components are the libc
bottom, the NID database, the packager and `liborbis`. If the maintainer disappears, a stranger can
clone and build exactly what the maintainer had.

---

## 1. Why

Two root causes; everything else follows from them.

**R1 — nobody owns the target.** The ABI of "a PS4 program" is currently agreed by nobody and defined
by four parties at once:

| party | what it asserts |
|---|---|
| Sony kernel + libkernel | FreeBSD 9 struct layouts, libthr pthreads, owns the TCB (`%fs`) |
| OpenOrbis musl 1.2.0 fork | musl/Linux headers, 32-bit `mode_t`, Linux clock ids, Linux `stack_t` order, Linux ioctl numbers, 16-bit `wchar_t`, built `--target=x86_64-scei-ps4` |
| OpenOrbis prebuilt libc++ 11 (Dec 2021) | compiled against those musl headers: wrong `st_size` offset, Linux `ETIMEDOUT` 110, 40-byte `pthread_mutex_t`, `#undef __FreeBSD__` patched into `__config` |
| the kit's compile line | `x86_64-pc-freebsd12-elf`, 32-bit `wchar_t`, `_BSD_SOURCE`, `-include orbis_prefix.h` |

`orbis-compat` is the fifth party, whose job is to reconcile the other four **at the link line, by
interposition, without being allowed to change any of them**. Every load-bearing rule in the tree is
the tax on that: `-isystem` ordering, `--whole-archive`, `-lc` last, the five loose `libc16_*.o`, the
force-included prefix header, `sysconf` as a macro, the `stat` interposers, the rebuilt
`condition_variable`, the 40-byte mutex pin, `_expect=17`, the content-hash pairing of Mesa to the
overlay's `include/`.

**R2 — the SDK is not an artifact.** It is a graph of checkouts joined by eight environment variables
(`OO_PS4_TOOLCHAIN`, `ORBIS_COMPAT_DIR`, `ORBIS_KIT_DIR`, `ORBIS_RUNTIME_DIR`, `ORBIS_PORTLIBS_DIR`,
`ORBIS_MESA_SRC`, `ORBIS_MESA_BUILD`, `ORBIS_CRT`), three of whose defaults point at one laptop. The
bootstrap block that resolves them is copied into six entry points and has already drifted three ways.
Mesa's cross file lives in a different repo from Mesa. There is no package to version, so versions are
coupled by comment and content hash. Nothing can be *installed*.

**Common parent.** "The SDK is upstream and this is a correction to it." OpenOrbis is treated as an
upstream that will fix itself. It will not for anything structural: `mode_t`, pthread sizes, `wchar_t`,
clock ids and `condition_variable` all require rebuilding libc++ and libc **together**, and libc++ has
not been rebuilt since December 2021 despite a two-year-old issue. The stated end state ("OpenOrbis
fixes its SDK and the file is deleted") depends on an event with no evidence of arriving.

### Facts that reframe the problem

1. OpenOrbis is **under-maintained, not abandoned** (v0.5.4 released 2026-01-04). Names, NIDs and header
   typos merge in weeks. Structural changes sit for years (PR #199 `wchar_t`, 2022; issue #262 libc++,
   2024). Nothing in this plan depends on either class landing.
2. The **`wchar_t` split is self-inflicted at the kit**, not by OpenOrbis. The SDK is internally
   consistent at 16 bits under `x86_64-scei-ps4`. The kit compiles consumers at
   `x86_64-pc-freebsd12-elf` (32-bit) against 16-bit libraries. `orbis_wchar32.c` (1524 lines), the
   `libc16_*.o` rename pass and the SIGSEGV in `wmemcpy` before `main()` are the cost of one flag.
3. **libkernel is FreeBSD's libc bottom half fused with libthr.** It owns the TCB and exports bare
   POSIX names beside the `sce*` ones. A libc whose `struct pthread` *is* the TCB (musl) is
   architecturally wrong here. A FreeBSD libc top half is reassembly, not a port.
4. **The kernel is FreeBSD 9, pre-ino64.** `struct stat` shear is one typedef (`mode_t` u32 vs u16).
   The ino64 reshape landed in FreeBSD 12.0, so any real-FreeBSD-headers plan pins to **11.x or
   earlier**; 11.4 is the last release with 9.x layouts and a modern libc.
5. **libSceLibcInternal is Dinkumware**, old-ABI `std::`, zero `std::__1` symbols. It can be a C
   library. It can never be the C++ library.
6. **The 422 stub `.so` files are regenerable from a name list.** They are generated at OpenOrbis CI
   time by `orbis-lib-gen` (archived, no LICENSE) from `ps4libdoc` (no LICENSE) as `void sym(){for(;;){}}`
   compiled with `gcc -shared`. NIDs are applied afterwards by `create-fself`:
   `SHA1(name + 518D64A635DED8C1E6B039B1C3E55230)`, first 8 bytes byte-swapped, Sony base64, 11 chars.
7. **`ps5-payload-dev/sdk` already has this shape** one org over: own libc bottom, FreeBSD header tree,
   libc++ 18 built from LLVM source into the sysroot, pacman-style recipes. Different license and loader
   model; the shape is validated.
8. **Nobody in this class runs anything on hardware in CI.** devkitPro compiles in a container; VitaSDK
   compiles and byte-compares; shadPS4 has no headless mode (their issue #1499, "Contributor Wanted").
   A console job is an opening, not a deficit.

---

## 2. Decisions

| id | decision | status |
|---|---|---|
| decision-1 | Own the sysroot. Stop correcting somebody else's by interposition. | accepted |
| decision-2 | C++ runtime: libc++/libc++abi/libunwind built from source at a pinned LLVM version — **first**, before any libc work. | accepted |
| decision-3 | Headers: FreeBSD 11.4, pinned, with the twelve kernel-boundary structs asserted against measurement. | accepted |
| decision-4 | C library: FreeBSD 11-stable `lib/libc` top half over libkernel exports (**C.1**). Fallback: libSceLibcInternal shim (**C.2**) if C.1's build extraction stalls three months. | accepted; the fallback is spent, see decision-22 |
| decision-5 | Flags live in a **clang config file**, not a CMake file. One file replaces `ps4-openorbis.cmake`'s code, `Makefile.orbis`'s transcription, `orbis.ini.in`'s sed and `orbis-env.sh`. | accepted |
| decision-6 | Ports: **vcpkg**, four-line `x64-orbis` triplet, overlay ports only where a patch is needed. Not pacman, not Conan, not Nix-as-the-contract. | accepted, see §7 for what would flip it |
| decision-7 | Keep OpenOrbis's Go tools (`create-fself`, `create-gp4`, `readoelf`) and PkgTool. GPL does not reach a tool's output; vendor their source into the release to close §6. | superseded for the three Go tools by ORB-26 and decision-23: `tools/orbis-elf.py` replaces them and they no longer ship, so there is no source to vendor. PkgTool stands. |
| decision-8 | Do not build compilers. Pin an LLVM release per SDK release; fetch LLVM's official tarball. | accepted |
| decision-9 | Threads stay libkernel's, with FreeBSD types. No wrapper except the measured default-stack-size policy. | accepted |
| decision-10 | One repository, one version, one artifact. `orbis-compat` and `orbis-porting-kit` merge in. The split was right while the two had different lifecycles; owning the libc ends that. | accepted, executing since 2026-09-21 (ORB-22, split into ORB-39..42) |
| decision-11 | Feature branches squashed to `main`; worktrees for parallel work. | accepted |
| decision-12 | Backlog.md for tasks; `.backlog/` task state untracked until the project matures, decisions tracked from the start. | accepted |
| decision-13 | Mesa stays a permanent fork. Plan the rebase cost in rather than planning to escape it. | accepted |
| decision-14 | Local first. No GitHub Actions until the first release needs them; repository private until then. | accepted |
| decision-15 | Target `x86_64-unknown-freebsd11`, 32-bit `wchar_t`. Was conditional on gate G2; unconditional since decision-22 closed it. See doc-7. | accepted |
| decision-16 | One ABI: the kernel's `struct stat` (16-bit `mode_t`). No narrow/wide split, no stat layout translation. | accepted |
| decision-17 | Portlibs live in their own prefix (`build/portlibs`), each stamped with the sysroot's header hash; a stale stamp stops a consumer's configure. | accepted |

The decision records themselves live in `.backlog/decisions/`, tracked in git, one file each with
context, decision and consequences. This table is a pointer, not the content.

### Rejected, with reasons

- **Keep patching via the overlay.** Cost is linear in port count forever; libc++ stays at 11; every
  C++20 codebase gets a shim; nothing can be installed. This is the option being left.
- **Fix OpenOrbis upstream as the plan.** Needs a rebuild, not patches, and commit access to make it
  stick — at which point their architecture becomes ours to maintain.
- **musl done properly.** Same syscall-layer cost as C.1 *plus* auditing every internal use of
  `struct pthread`, `__lock`, `__wait`, `__futexwait` (stdio, malloc, atexit, once, sem, locale) onto
  libkernel primitives — after which musl's `pthread.h` is gone anyway. It fights the libc's central
  design assumption; FreeBSD's does not. Second choice.
- **picolibc / newlib.** Built for kernels with no VFS. The PS4 has a VFS, sockets, signals, dirents,
  a real `mmap`. No locale, no regex, no iconv, no `getaddrinfo`.
- **llvm-libc.** Threads are Linux-futex-only, POSIX coverage incomplete, no non-Linux OS layer.
  Revisit ~2030; keep the libc swappable so that revisit is cheap.
- **Cosmopolitan.** Raw syscalls; the syscall instruction may only issue from libkernel's text.

---

## 3. Target architecture

```
orbsdk/                             ONE repository, ONE version, ONE artifact
  llvm.lock                         pinned LLVM release; installer fetches LLVM's official tarball
  abi/                              THE TRUTH TABLE: measured facts as static_asserts + generated ABI.md
  nids/                             NID database, YAML per module, MIT: names + NIDs + arg counts
  sysroot/
    headers/                        FreeBSD 11.4 sys/ + include/ (BSD-2), patched by measurement; sce/ (ours)
    libc/                           FreeBSD libc top half over libkernel (or the C.2 shim); meson
    crt/                            crt1/crti/crtn/crtbegin/crtend, MIT, measured layouts
    runtimes/                       libc++, libc++abi, libunwind, compiler-rt builtins from LLVM source
    stubs/                          import libraries generated from nids/; SONAME = Sony module name
    liborbis/                       jit, boot/crash, log, env, ime, data  (the runtime roof)
  toolchain/
    orbis.cfg                       clang config file (see decision-5)
    bin/orbis-clang, orbis-clang++  symlinks or 3-line wrappers; CC=orbis-clang works everywhere
    bin/orbis-pkg-config            PKG_CONFIG_LIBDIR at the sysroot, --static
    bin/orbis-cmake                 exec env CMAKE_TOOLCHAIN_FILE=<sdk>/share/cmake/Orbis.cmake cmake "$@"
    share/cmake/Orbis.cmake         ~40 lines: SYSTEM_NAME Orbis, sysroot, compilers, find modes
    share/cmake/Platform/Orbis.cmake  orbis_create_eboot, orbis_create_pkg, ORBIS TRUE
    share/meson/cross/orbis.ini     shipped, not templated
  tools/                            create-fself, create-gp4, readoelf, PkgTool (vendored source + prebuilt),
                                    make-pkg, gen-icon0, deploy, logs
  vcpkg/
    triplets/x64-orbis.cmake        4 lines + chainload of Orbis.cmake
    ports/                          overlay ports: sdl2, mesa-orbis, ...
  patches/                          SERIES registry, now per-port under vcpkg/ports/<name>/
  ci/                               sdk build, ABI asserts, sysroot smoke, ports matrix, console job
  installer/                        install.sh, Dockerfile, Homebrew formula, setup GitHub action
```

Separate repos, unchanged in role: `mesa-ps4` (a product; releases as the `mesa-orbis` overlay port,
installing `libvulkan.a` thunks, `OrbisMesa::GL`, and a `VulkanConfig.cmake`/`OpenGLConfig.cmake` so
`find_package(Vulkan)` and `find_package(OpenGL)` finally work), the `SDL` fork, each game/emulator
port, `website`, `ps4-mesa-docs`.

### The clang config file (decision-5)

`<sdk>/toolchain/x86_64-unknown-freebsd11.cfg`:

```
--sysroot=<CFGDIR>/../sysroot
-D__ORBIS__ -D__PS4__ -DPS4 -DORBIS
-fPIC -funwind-tables -fuse-init-array
-stdlib=libc++ -fuse-ld=lld
$-T<CFGDIR>/orbis.ld
$-Wl,--eh-frame-hdr
$-Wl,--no-rosegment
$-Wl,-z,max-page-size=0x4000
$-lorbis $-lkernel
```

Clang loads `<triple>-clang.cfg`, else `<driver>.cfg` + `<triple>.cfg`, from the user dir, the system
dir, then the clang executable's own directory. `<CFGDIR>` makes it relocatable. `$`-prefixed options
are linker-only and are placed after inputs. Keep all four platform macros defined — names here are
read by tools nobody in this org wrote — but write new code against `__ORBIS__`.

`-fuse-init-array` is listed for the record, not because it is needed: measured at LLVM 22.1.8,
the FreeBSD driver emits `.init_array` at `freebsd11` and `freebsd12` alike. An earlier version of
this file claimed it defaults to `.ctors` below 12; that was read from older sources and is
withdrawn. See ORB-8.

### How a port declares what it needs

A normal upstream tree plus at most three things it would carry for any platform: a `vcpkg.json`
dependency list, a platform backend directory (`src/video/orbis`, `ps4/og_sound_orbis.cpp` — legitimate
and unavoidable), and `#ifdef __ORBIS__` where upstream has no FreeBSD arm. With a faithful FreeBSD
sysroot most upstream FreeBSD arms are already correct.

No `build.sh`. No bootstrap block. No `ORBIS_*` variables. No transcription of flags. RetroArch becomes
`make CC=orbis-clang platform=orbis` with a ~40-line platform stanza of the shape every other console
already has in that Makefile — and which is therefore upstreamable.

### The ABI truth table (`abi/`)

The measurement corpus is the single most valuable asset in the org and it currently lives in README
prose. Promote it: `abi/orbis_abi.h` holding `static_assert(offsetof(struct stat, st_size) == 72)` and
the rest; `abi/measure/` holding the probe that produced each number and the console log it came from;
`abi/ABI.md` **generated** from the asserts. Every SDK build compiles `orbis_abi.h` against the sysroot
headers, so a drifting header fails the build rather than a user.

This deliverable's value does not depend on any other decision in this plan, and it is the one thing a
second contributor could not reconstruct from anything else.

---

## 4. Phases

Progress is tracked in the backlog (milestones m-0 to m-5), not here. As of 2026-09-21 Phase 0 is
complete and Phase 1 is in progress.

Each phase ends in something usable. **[IRREVERSIBLE]** decisions are placed as late as they can safely
go, and each is gated on a stated measurement.

### Phase 0 — this month

- [ ] **Build libc++ / libc++abi / libunwind from source** at a pinned LLVM release (pick the version
      Homebrew and Ubuntu both ship today), against `orbis-compat/include` + SDK headers, with `mode_t`
      narrowed to 16-bit and the four `pthread_*attr_t` pointer-sized. Reference: OpenOrbis do this in
      their own CI with `-DLIBCXX_HAS_MUSL_LIBC=1 -DCMAKE_SYSROOT=<toolchain> -D_LIBUNWIND_IS_BAREMETAL=1`.
      **Then link OpenGothic against it and delete `cxx20shim/`, the `condition_variable` rebuild and
      the four `stat` interposers.** Costs a week, needs no libc decision, and decides whether the whole
      plan is real. → gate **G1**.
- [ ] **Collapse the directory variables** into one `ORBIS_SDK` root with the current layout staged
      under it. The CMake toolchain file, `orbis-env.sh` and the composite action derive the rest. Delete
      the six bootstrap blocks in favour of `source $ORBIS_SDK/env.sh`. Mechanical; removes a whole class
      of drift immediately.
- [ ] **Write `abi/orbis_abi.h`** from the measurements already in README/PLAN prose. Compile it in
      every existing CI job.
- [ ] **Clean-room `orbis.ld`.** `orbis-tls.ld` is a GPL-3.0 derivative of the SDK's `link.x` shipped as
      MIT — a licensing error in our own repo today, independent of what reaches the binary. It is
      ~100 lines of ordinary PIE layout plus three PS4 facts: 0x4000 alignment, forced `.got.plt`,
      `sce_process_param`. An afternoon. Do it before the next kit tag.
- [x] **Make the MIT crt the default** (`ORBIS_CRT=own`). `crtlib.o` is bare GPL-3.0 with no runtime
      exception and links into every PRX. (Superseded: orbsdk's own clean-room crt, ORB-36, doc-19.)

**Gate G1** — libc++ built from source links OpenGothic, and the three deletions above hold. If G1
fails, stop and diagnose before Phase 1; the sysroot plan rests on it.

### Phase 1 — a sysroot, still on OpenOrbis's libc (1–3 months)

- [x] Lay out `sysroot/usr/{include,lib,lib/pkgconfig,lib/cmake}`. Merge the SDK's musl headers with
      our corrected ones — **the corrected file wins outright; no more `#include_next`**. Add our libc++,
      our crt, OpenOrbis's `libc.a` renamed into place. (ORB-11, crt ORB-36, doc-10, doc-19)
- [x] Bootstrap `nids/` from ps4libdoc's names ∩ the exports of the modules on the console. MIT. Credit
      ps4libdoc. Generate import libraries with `SONAME` set to the Sony module name, so `DT_NEEDED` is
      right without `create-fself`'s dictionary; stubs are `.S` files of 11-byte returns. (ORB-12,
      doc-18; BSD-2-Clause; the 126 libraries that needed create-fself's dictionary are answered by
      orbis-elf reading nids/ instead, ORB-26)
- [x] Clang config file; `orbis-clang`, `orbis-clang++`, `orbis-pkg-config`, `orbis-cmake` wrappers;
      `CMAKE_SYSTEM_NAME Orbis` plus a Platform module; a **shipped** meson cross file. `CMAKE_SYSROOT`
      for real. (ORB-13, doc-16)
- [x] RetroArch: `Makefile.orbis` driven by `orbis-clang`, with no flag transcription left. RetroArch
      has no `platform=` stanza to use; vita and switch keep their own Makefiles too. (ORB-15)
- [x] A local build script produces `orbsdk-0.x-<host>.tar.zst`; move one product onto it. (ORB-16, doc-17)

**End state.** Installable by someone else for the first time. The overlay still exists as interposers
over OpenOrbis's `libc.a`, but it is *inside* the sysroot package and no consumer knows about it.

**[IRREVERSIBLE] at the end of Phase 1: the triple and `wchar_t` width.** Gated on measurement **M1**.
After this, every published binary in the cache carries the choice.

### Phase 2 — the libc (3–12 months, elastic)

- [ ] Extract FreeBSD 11-stable `lib/libc` into a meson build over libkernel exports. (Headers and
      top half: ORB-18, doc-20. Syscall bottom: ORB-56. hello: ORB-57. Products: ORB-58. The four
      are stacked branches that reach `main` together, because the sysroot is swapped in place.) Replace the
      `syscalls.master`-generated bottom with a table mapping `__sys_open` → libkernel `open`/`_open`;
      the cancellation-point interposer layer collapses to direct calls. `__error` is libkernel's.
      Scope: `gen`, `stdio`, `stdlib`, `string`, `locale`, `regex`, `gdtoa`, `inet`, `net`, `resolv`,
      `iconv`, `posix1e`, `amd64` (~1000 files). Drop `rpc` and `yp`; `nls` came in after all, because
      libc++'s messages facet needs `catopen` (ORB-58). `lib/msun` and `lib/libstdthreads` are built
      beside it, and compiler-rt's builtins beside those (decision-20).
- [ ] Platform patches, each replacing an interposer that then dies: allocator page source on
      `sceKernelMapDirectMemory` (ORB-59: jemalloc takes its pages through its own `pages_map`, so the
      carve-out pool is unreachable and every heap is flexible memory again), userland cwd tracking
      (~100 lines; the kernel returns ENOSYS for `getcwd` and refuses relative paths), resolver init via
      `sceNetGetDnsInfo`, klog/`/data` stdio via `funopen` rather than redefining `abort`, timers over
      `ktimer_*`, `clock_gettime` over the process counter, the measured default thread stack.
- [x] Bring up and swap `libc.a`. The headers could not stay musl's, so the sysroot's are FreeBSD's
      (ORB-18); the allocator is jemalloc with the kernel's page size compiled in (decision-19), and
      `tests/libc/hello` passes 15 checks on the console (ORB-57). Products follow in ORB-58.
- [ ] `ci/console.yml`: self-hosted runner (a Pi in the same room is enough), install the `.pkg` over
      FTP, launch, pull the klog. Run a libc test subset (FreeBSD `lib/libc/tests`, or the posixtestsuite
      subset Emscripten uses — pthread, strftime, time), the sysroot smoke programs, and a CTS subset
      for Mesa. See **M3** for the unresolved launch step.
- [ ] Merge `orbis-compat` and `orbis-porting-kit` into this repo (decision-10). Archive `orbis-compat` with a
      README pointing at `abi/` and `liborbis`.

**Gate G2 — CLOSED on C.1, 2026-09-22 (decision-22).** The clock started the morning ORB-18 began and
never got near its three-month bound: one day to hello on hardware, two to a playable game. C.2, the
libSceLibcInternal shim, is not taken and is not kept warm; decision-22 lists the Dinkumware gaps it
would have had to fill, for the record of what was declined.

**[IRREVERSIBLE] the libc choice is now made.** `FILE`, `locale_t`, `jmp_buf`, `pthread_*` and
`struct stat` are FreeBSD 11's, and every portlib built from here carries them. That is what unblocks
ORB-14 and ORB-23 — and what makes them the point past which a different libc means rebuilding the
catalogue rather than one sysroot.

### Phase 3 — the catalogue and the strangers (ongoing)

- [ ] `vcpkg/triplets/x64-orbis.cmake` plus overlay ports for zlib, SDL2 and `mesa-orbis`.
      `vcpkg install sdl2 --triplet x64-orbis` works. After G2, so the ports are built against the API
      that stays (ORB-14; moved here from Phase 1 on 2026-09-22).
- [ ] Curated ports list built nightly from an empty cache; binary cache on R2 (`cache.prx0.com`,
      objects at `{name}/{version}/{sha}`, CI writes, users read).
- [ ] `install.sh`, Homebrew tap, Docker image and the GitHub action all consuming the **same** artifact.
- [ ] One-page README. `CONTRIBUTING.md` whose only path is "add or fix a vcpkg port" — the
      contribution that scales and needs no knowledge of SDK internals. ADRs replace the ⚠ prose.
- [ ] Upstream PRs, two of them: the SDL orbis backend (upstream already carries `ps2`, `psp`, `vita`,
      `n3ds`) and the RetroArch platform stanza (upstream already carries a dozen console stanzas in
      that Makefile). A faithful-FreeBSD target makes both upstreamable in a way a musl-over-FreeBSD
      target never was.
- **Mesa is a permanent fork and is planned as one.** Not for technical reasons — `detect_os.h`,
      `futex.h` and the `MESA_SYSTEM_HAS_KMS_DRM` plumbing would be defensible patches — but because
      the review process is long, the PS4 is exotic to that project, and a 10,838-line
      `ac_orbis_drm.c` replacement was never going upstream anyway. `mesa-ps4`'s own README recorded
      this on 2026-08-21 and it stands. Plan the rebase cost in, rather than planning to escape it:
      that is what the replace-whole-file strategy already buys, and why `radv_queue.c` (+709) and
      `radv_cmd_buffer.c` (+706) are the two files to watch.
- [ ] Headless mode for shadPS4 (their issue #1499). Turns "runs on the emulator" into a PR gate that
      needs no hardware, and it is the same kind of platform-predicate work as `MESA_SYSTEM_HAS_KMS_DRM`.
- [ ] CI wraps `scripts/package-sdk.sh` and `tests/sdk/check.sh` on every push, for every host
      `llvm.lock` pins, with a setup action that takes one input, the version. decision-14 expires
      here. (ORB-52; split from ORB-16 on 2026-09-22.)

### Phase 4 — optional, long horizon

- [x] Clean-room `orbis-elf` replacing `create-fself`, `create-gp4` and `readoelf`. It was never
      really optional (ORB-26, doc-22, decision-23). `tools/orbis-elf.py` writes an `.oelf` and a
      fake-signed SELF byte-identical to what the predecessor wrote, emits the `.gp4`, and dumps an
      image; the three GPL-3.0 Go binaries no longer travel in the release, so an object without its
      source no longer ships. The reason it mattered: `create-fself` published an export library for a
      `.prx` and none for an eboot, discarding the 31 overrides the eboot's own `.dynsym` already
      carried, so nothing a module imported could bind to the program that loaded it. Now an eboot can
      publish a deliberate list and the console binds a module to it, for a function and for a data
      object — which is what a module needs in order to use the host's libc instead of linking a
      private copy, and the only clean answer to a module's thread-locals landing in the host's TLS
      block (ORB-62) and to a heap per `.prx` (decision-19).
- [ ] Reassess llvm-libc (~2030).
- [ ] A `.prx`/shared-library story (ORB-28), now unblocked rather than behind `orbis-elf`
      (decision-23, decision-24): a module is a real shared object and an eboot can publish an
      export library, both measured on the console, so what is left is the verdict on what to
      publish and how to version it. A module imports `malloc`, the
      locale and stdio from the eboot rather than carrying its own. libretro's cores are what
      justifies it, and ORB-62 is what makes it necessary rather than tidy.

---

## 5. Open measurements

Each is cheap, each unblocks a decision, none is started.

| id | question | method | cost | blocks |
|---|---|---|---|---|
| **M1** | Do sce struct layouts agree under `x86_64-scei-ps4` and `x86_64-unknown-freebsd11`? | Compile `include/orbis/*.h` under both triples; `static_assert` every `sizeof` and field offset. The only OS-target differences that can move a layout are the bit-field alignment rule and `NewAlign`. | afternoon | **the deferred triple decision, ORB-17** |
| **M2** | How much of the sce API actually takes `wchar_t*` in *structs*, not just parameters? | `grep -r wchar_t include/orbis` plus a sizeof survey. Expected answer: the IME dialog and a handful of string utilities, i.e. `char16_t` is fine. | afternoon | **the deferred triple decision, ORB-17** |
| **M3** | Is there a clean host-initiated "launch title X" path on a jailbroken PS4? | Study what GoldHEN/ps4debug expose; `sceLncUtilLaunchApp` from a resident payload is the shape; `ps5-payload-dev`'s `elfldr`/`klogsrv` are the precedent. Fallback: a manual `orbis-test` command. | unknown | `ci/console.yml` |
| **M4** | Do FreeBSD 11 `struct kevent`, `sigaction`, `rusage` match libkernel's actual writes? | The existing probe method, one console session per struct. | hours each | Phase 2 headers |
| ~~**M5**~~ | What exactly does clang's FreeBSD driver add at this version? | **Measured, 2026-09-20.** `-###` at the pinned version rather than reading the source. Answered: see doc-3. | done | the config file |

---

## 6. Deletions

**Stops existing:** `orbis-compat` as an overlay; `liborbis-compat.a` and `--whole-archive`; the five
`libc16_*.o`; `orbis_wchar32.c`; `orbis_prefix.h` as a force-include; every `-isystem` ordering rule
and the `std::abs` try_compile; `orbis_compat_verify()`; the eight `ORBIS_*`/`OO_*` variables and their
ladders; the six copied bootstrap blocks; `Makefile.orbis`'s 968 lines; `orbis.ini.in` + sed;
`orbis-tls.ld`; `ORBIS_CRT=sdk`; `portlibs/*.recipe` and `orbis-portlib.sh`; `setup-orbis`'s two modes
and the content-hash pairing; `make-sdk-bundle.sh` / `verify-sdk-bundle.sh` / `bundle-gate.sh`; the
"bundle" as a pruned copy of OpenOrbis's tarball; the `~/src-ps4` defaults; `BUNDLE.txt` with
`gate=`/`pairing=`; the hand-synced `_expect=17` and CI cache keys; committed `.o` files and logs; the
405 ⚠ markers as a tracking system.

**Survives, unchanged in substance:** every measurement; `orbis_jit`/`orbis_boot`/log/env/ime/data as
`liborbis`; the MIT crt; `vkloader/gen.py` (moves inside the Mesa port — its reasoning is right: "a
hand-written list would rot, and it would rot into a link error in a file nobody edited");
`make-pkg.sh`'s tool sequence as `orbis_create_pkg`; `gen-icon0.py`; `deploy.sh`/`logs.sh`; the SERIES
schema with `exit:` and `upstream-status:`; the negative-control and mutation-test discipline;
`orbis-new`; the website.

**Debt that does not matter and must not consume a week:** committed `.o` files, 156 MB of gitignored
log pulls, `sed -i.bak` on generated output, the five-candidate `make-pkg.sh` search, `file(GLOB)` on
the link line, the OpenSSL-1.1 `.deb` download inside `make-pkg.sh`, stale doc references to the
pre-split layout, "16 sources" vs 17, the two parked flycast patches, the contested classification of
`orbis_timer.cpp`. None of it grows with port count; most of it disappears when the things around it do.

### What was right and must not be undone

Given the constraint that the SDK was untouchable, the overlay's mechanisms were the *only* correct
ones, each documented with its failure mode and a negative control. The constraint was the fault, not
the engineering. Specifically keep: "measured, not declared"; tests with negative controls and the rule
that a test which cannot fail is not a test; three exactly-asserted exit codes with `4 = INCOMPLETE`
never silently a pass; mutation-tested release tooling; `upstream:` vs `fork:` and `exit:` routes with a
weekly dry-apply job (better patch hygiene than devkitPro has); a flat portlib prefix with no
per-console subdirectory; SHA-only cache pins; `ps4-mesa-docs` as explicitly not a build input; static
everything until the libc is ours.

---

## 7. Risks and open posture

- **Bus factor one.** Unpushed work is the acute form of it and is being cleared separately, outside
  this plan. The chronic form is what the rest of this document addresses: a system that cannot be
  installed or rebuilt from its own inputs has a bus factor of one even when every commit is pushed.
- **A year with no product release.** Phase 2 is the interesting work and the products are what users
  download. The phasing keeps products shipping on the Phase 1 sysroot while the libc happens
  underneath. Hold that ordering even when the libc is more interesting than the next RetroArch build.
- **Licensing, stated plainly.** `crtlib.o` is bare GPL-3.0 with no runtime exception and links into
  every PRX; the sce headers under `include/orbis/` are bare GPL-3.0 by repository default and compile
  into every program. Under the FSF's own reading that makes every OpenOrbis-built PRX arguably GPL-3.
  Nobody will enforce it against homebrew; it is still true. Our own MIT crt fixes the object today
  (Phase 0); our own sce headers fix the rest (Phase 1). Redistributing a pruned OpenOrbis tarball is
  permitted with source or a written offer — we ship a pointer, which is neither; vendoring the tool
  sources closes it, and after Phase 1 we are not redistributing their tarball at all.
- **Sony.** Mirror VitaSDK's posture in a `LEGAL.md`: explicit non-affiliation, no Sony bytes, a
  facts-only database, fake-signed output that only loads on jailbroken systems. The one thing never to
  do is ship a Sony binary; today we do not (`libc.prx` and `libSceFios2.prx` in the package are
  OpenOrbis's empty placeholders).
- **Governance.** Permissive throughout (MIT or BSD-2; the FreeBSD headers force BSD-2 for that package
  and that is fine). DCO sign-off, not a CLA. `GOVERNANCE.md` is premature at one person, but have
  VitaSDK's clause ready: if only one maintainer is currently active, a historical maintainer may
  approve. **Explicitly invite forks and repackaging** — devkitPro's trademark posture is exactly wrong
  for a bus-factor-one project. The Homebrew tap and the Docker image should be things anyone can
  regenerate.
- **What would flip decision-6 to PKGBUILD:** wanting to share recipes with `ps5-payload-dev` (GPL-3, and their
  model installs packages *onto the console* — an app-store use vcpkg does not serve), or deciding that
  a console-side package repository is part of the product. Then `pacbrew`'s shape with `arch=('orbis')`
  is the sibling to join. Otherwise the cross-compile catalogue is the scaling problem and vcpkg solves
  it with the least maintenance per port.

---

## 8. Next

See the backlog: `backlog task list --plain`. On 2026-09-22 ORB-22 and ORB-42 are done: every fork
builds through orbsdk alone, OpenGothic, sonic3air, RetroArch with its cores and deqp-vk run on the
console, and orbis-compat and orbis-porting-kit are archived. The core sweep and the smoke test
closed platform gaps (ORB-32 arc4random, ORB-44 PTHREAD_STACK_MIN, ORB-45 libc.a's stat readers,
ORB-47 ENODATA and __cxa_thread_atexit, ORB-48 Sony's UTF-16). Open: deqp-vk runs out of host memory
in object_management where the predecessor passed 134/134 (ORB-50, which blocks the _umtx_op A/B of
ORB-35), realpath's ENOSYS (ORB-49), and Phase 2: the libc (ORB-18) and gate G2 (ORB-20).

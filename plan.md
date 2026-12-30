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
| decision-12 | Backlog.md for tasks; `.backlog/` task state untracked until the project matures, decisions tracked from the start. | **superseded** by decision-33 |
| decision-13 | Mesa stays a permanent fork. Plan the rebase cost in rather than planning to escape it. | accepted |
| decision-14 | Local first. No GitHub Actions until the first release needs them; repository private until then. | accepted |
| decision-15 | Target `x86_64-unknown-freebsd11`, 32-bit `wchar_t`. Was conditional on gate G2; unconditional since decision-22 closed it. See doc-7. | accepted |
| decision-16 | One ABI: the kernel's `struct stat` (16-bit `mode_t`). No narrow/wide split, no stat layout translation. | accepted |
| decision-17 | Portlibs live in their own prefix (`build/portlibs`), each stamped with the sysroot's header hash; a stale stamp stops a consumer's configure. | accepted |
| decision-18 | Defects that exist only in the SDK's musl are not fixed here; they close when the libc is replaced. | **superseded** by decision-22: the libc was replaced, so the whole class is retired |
| decision-19 | jemalloc is the allocator, with the kernel's 16 KiB page compiled in and no `vm.overcommit` sysctl. | accepted; its page source landed in ORB-59 as page hooks, not chunk hooks |
| decision-20 | The default link provides the whole C environment (`-lm`, `-lstdthreads` always); each override is forced by name with `-Wl,-u`, and `--whole-archive` is gone. | accepted |
| decision-21 | `sysroot/headers` may carry a header FreeBSD does not ship, when it only renames an existing declaration (`execinfo.h`, `endian.h`, `malloc.h`). | accepted |
| decision-22 | **[IRREVERSIBLE]** Gate G2 closes on C.1: the C library is FreeBSD 11-stable's `lib/libc` over libkernel. C.2 is declined and not kept warm. | accepted |
| decision-23 | An eboot may publish an export library, from an explicit list, and a module binds to it; the consumer's module name comes from a database, not a flag. | accepted |
| decision-24 | **[IRREVERSIBLE for every `.prx`]** An executable is linked `-pie`; a loadable module is linked `-shared -Bsymbolic`. No `-ftls-model` anywhere. | accepted |
| decision-25 | A documentation directory names a subject; a status is never a directory; a document is cited by id, never by path. The rules are in `CLAUDE.md`; the tree is doc-23. | accepted; annotated as one of the two records that fail `CLAUDE.md`'s own bar for a decision |
| decision-26 | The sysroot carries what the platform **is**; a portlib carries what a program **chooses**. A library a portlib provides is not in the sysroot, and `orbis-portlib.sh check --all` fails by path if it is. | accepted |
| decision-27 | The `C` locale is UTF-8, installed by `lib/libc/locale/none.c`'s static initialisers. Encoding only: classification above U+00FF still answers 0. | accepted |
| decision-29 | One repository serves two targets, PS4 and PS5, chosen by `ORBSDK_TARGET`. | accepted, see §9 |
| decision-30 | A PS5 build defines `__PROSPERO__` and no PS4 macro; `__ORBSDK__` is defined on both. | accepted |
| decision-31 | The PS5 deliverable is an installed native title; a payload is only a probe. | accepted, conditional on gate G3 |
| decision-32 | Sony's declarations come from orbabi, pinned, for both targets. | accepted |
| decision-33 | Tasks live in beads, not in commits; decisions and documents are markdown under `docs/`. | accepted |
| decision-34 | The names behind the stubs come from orbabi first, `ps5rs`'s included. | accepted |
| decision-35 | A program is built from `ports/<program>`; a fork is for a large change. | accepted |
| decision-36 | Programs get the X11 they expect, over SDL2. | accepted |

The decision records themselves live in `docs/decisions/`, tracked in git, one file each with
context, decision and consequences. This table is a pointer, not the content.

⚠ **This table stopped at decision-17 until 2026-09-23, so decisions 18 through 24 existed only as
files** — including both of the irreversible ones. A table that is the advertised pointer to the
decisions and silently omits the two that cannot be undone is worse than no table, which is why the
rule is now explicit: **a new decision is added here in the same commit that creates it.**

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
  tools/                            orbis-elf (own, BSD-2: oelf, SELF, gp4, dump), orbis-nids + nids/,
                                    PkgTool (LGPL, run not linked), make-pkg, gen-icon0, deploy, logs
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

Progress is tracked in beads (one epic per phase), not here. As of 2026-09-23 **Phases 0, 1
and 2 are complete** — both gates are closed, the libc is FreeBSD's and the products run on the console
— and Phase 3, the port catalogue, is what is left. `bd list` is the live state.

⚠ **The boxes below said otherwise until 2026-09-23, and they said it beside prose that contradicted
them**: four of Phase 0's five were unticked while the paragraph above them called the phase complete,
and Phase 2's libc line was unticked while its own gate section said G2 had closed on it. They are
ticked now. The lesson is the one CLAUDE.md already states for task state — the transition rides along
with the commit that does the work — and it applies to this file too, which is why this list is
deliberately *coarse*: one box per deliverable, with the task ids that carry the detail. A checklist
maintained in two places drifts in one of them.

Each phase ends in something usable. **[IRREVERSIBLE]** decisions are placed as late as they can safely
go, and each is gated on a stated measurement.

### Phase 0 — this month

- [x] **Build libc++ / libc++abi / libunwind from source** at a pinned LLVM release (pick the version
      Homebrew and Ubuntu both ship today), against `orbis-compat/include` + SDK headers, with `mode_t`
      narrowed to 16-bit and the four `pthread_*attr_t` pointer-sized. Reference: OpenOrbis do this in
      their own CI with `-DLIBCXX_HAS_MUSL_LIBC=1 -DCMAKE_SYSROOT=<toolchain> -D_LIBUNWIND_IS_BAREMETAL=1`.
      **Then link OpenGothic against it and delete `cxx20shim/`, the `condition_variable` rebuild and
      the four `stat` interposers.** Costs a week, needs no libc decision, and decides whether the whole
      plan is real. → gate **G1**.
- [x] **Collapse the directory variables** into one `ORBIS_SDK` root with the current layout staged
      under it. The CMake toolchain file, `orbis-env.sh` and the composite action derive the rest. Delete
      the six bootstrap blocks in favour of `source $ORBIS_SDK/env.sh`. Mechanical; removes a whole class
      of drift immediately.
- [x] **Write `abi/orbis_abi.h`** from the measurements already in README/PLAN prose. Compile it in
      every existing CI job.
- [x] **Clean-room `orbis.ld`.** `orbis-tls.ld` is a GPL-3.0 derivative of the SDK's `link.x` shipped as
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

- [x] Extract FreeBSD 11-stable `lib/libc` into a meson build over libkernel exports. (Headers and
      top half: ORB-18, doc-20. Syscall bottom: ORB-56. hello: ORB-57. Products: ORB-58. The four
      are stacked branches that reach `main` together, because the sysroot is swapped in place.) Replace the
      `syscalls.master`-generated bottom with a table mapping `__sys_open` → libkernel `open`/`_open`;
      the cancellation-point interposer layer collapses to direct calls. `__error` is libkernel's.
      Scope: `gen`, `stdio`, `stdlib`, `string`, `locale`, `regex`, `gdtoa`, `inet`, `net`, `resolv`,
      `iconv`, `posix1e`, `amd64` (~1000 files). Drop `rpc` and `yp`; `nls` came in after all, because
      libc++'s messages facet needs `catopen` (ORB-58). `lib/msun` and `lib/libstdthreads` are built
      beside it, and compiler-rt's builtins beside those (decision-20).
- [ ] Platform patches, each replacing an interposer that then dies. One of seven is done:
      - [x] the allocator's page source. ORB-59 gave jemalloc three weak page hooks in `pages.c`,
            provided by `orbis_mmap.cpp`, so every heap is direct memory again. The line here used to
            end "so the carve-out pool is unreachable and every heap is flexible memory again", which
            was the statement of the problem, not of the fix. ⚠ ORB-63 is the receipt for how narrow
            that hook's contract is: the same hook reporting a successful *decommit* stopped `calloc`
            zeroing.
      - [ ] userland cwd tracking (~100 lines; the kernel returns ENOSYS for `getcwd` and refuses
            relative paths), resolver init via `sceNetGetDnsInfo`, klog/`/data` stdio via `funopen`
            rather than redefining `abort`, timers over `ktimer_*`, `clock_gettime` over the process
            counter, the measured default thread stack. All ORB-19, which is what `liborbis-compat.a`'s
            nine remaining members are waiting for (doc-11).
- [x] Bring up and swap `libc.a`. The headers could not stay musl's, so the sysroot's are FreeBSD's
      (ORB-18); the allocator is jemalloc with the kernel's page size compiled in (decision-19), and
      `tests/libc/hello` passes 15 checks on the console (ORB-57). Products follow in ORB-58.
- [ ] `ci/console.yml`: self-hosted runner (a Pi in the same room is enough), install the `.pkg` over
      FTP, launch, pull the klog. Run a libc test subset (FreeBSD `lib/libc/tests`, or the posixtestsuite
      subset Emscripten uses — pthread, strftime, time), the sysroot smoke programs, and a CTS subset
      for Mesa. See **M3** for the unresolved launch step.
- [x] Merge `orbis-compat` and `orbis-porting-kit` into this repo (decision-10). Archive `orbis-compat` with a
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

## 5. Measurements

⚠ **This section said "Each is cheap, each unblocks a decision, none is started" until 2026-09-23, by
which time six of the seven were answered and two of them had never been listed here at all.** Each
*was* cheap and each *did* unblock a decision, which is the part worth keeping: the pattern is that a
named, costed question with a stated blocker gets answered within days. **M3 is the one open.**

| id | question | method | cost | blocks | answer |
|---|---|---|---|---|---|
| ~~**M1**~~ | Do sce struct layouts agree under `x86_64-scei-ps4` and `x86_64-unknown-freebsd11`? | Compile `include/orbis/*.h` under both triples; `static_assert` every `sizeof` and field offset. The only OS-target differences that can move a layout are the bit-field alignment rule and `NewAlign`. | afternoon | the triple decision, ORB-17 | **done** 2026-09-21 (ORB-6, doc-2): all 84 layouts that compile are byte-identical |
| ~~**M2**~~ | How much of the sce API actually takes `wchar_t*` in *structs*, not just parameters? | `grep -r wchar_t include/orbis` plus a sizeof survey. Expected answer: the IME dialog and a handful of string utilities, i.e. `char16_t` is fine. | afternoon | the triple decision, ORB-17 | **done** 2026-09-21 (ORB-7, doc-2): five pointers and one field; `char16_t` is enough (ORB-48) |
| **M3** | Is there a clean host-initiated "launch title X" path on a jailbroken PS4? | Study what GoldHEN/ps4debug expose; `sceLncUtilLaunchApp` from a resident payload is the shape; `ps5-payload-dev`'s `elfldr`/`klogsrv` are the precedent. Fallback: a manual `orbis-test` command. | unknown | `ci/console.yml` (ORB-21) | **open** — ORB-10 |
| ~~**M4**~~ | Do FreeBSD 11 `struct kevent`, `sigaction`, `rusage` match libkernel's actual writes? | The existing probe method, one console session per struct. | hours each | Phase 2 headers | **done** (ORB-9) |
| ~~**M5**~~ | What exactly does clang's FreeBSD driver add at this version? | **Measured, 2026-09-20.** `-###` at the pinned version rather than reading the source. Answered: see doc-3. | done | the config file | **done** — and it corrected this file: `-fuse-init-array` is the default at `freebsd11`, see §3 |
| ~~**M6**~~ | What does this kernel say its page size is? | `getpagesize()` and `sysconf`, then a negative control: write 4 KiB past a 4 KiB read-only `mprotect` range and see whether it faults. | hours | `LG_PAGE`, `max-page-size`, `PAGE_SHIFT` | **done** 2026-09-21 (ORB-31, doc-8): both answer 16384 and the write faulted, so the kernel *enforces* 16 KiB. Now `ORBIS_ABI_PAGE_SIZE`, `sysroot/patches/freebsd/0001` and jemalloc's `LG_PAGE 14` |
| ~~**M7**~~ | Are the three kernel numbers still inherited from the predecessor right? | Re-measure on hardware rather than inherit: `SA_ONSTACK`, libkernel's `_umtx_op` semantics, the direct-memory granule. | one session | the sysroot's constants | **done** 2026-09-21 (ORB-33, doc-8): the granule is **16 KiB, not the 2 MiB** that had been carried over. The `_umtx_op` A/B moved to ORB-35 |
| ~~**M8**~~ | Does a native, fake-signed title run on our PS5, and what must its package contain? | A native title known to work first, then a minimal orbsdk image. | days | gate G3 (ORB-101), all PS5 runtime work | **done** 2026-12-29 (doc-29 section 6): it runs, as a folder with `eboot.bin`, `sce_module/libc.prx` and `sce_sys/`. It must import `Need_sceLibcInternal`. Which `param.json` and SELF fields are needed was not varied |

M6 and M7 were numbered in this series by ORB-31 and ORB-33 and were never added here, which is how a
measurement register quietly stops being the register. **A new M-number is added to this table in the
commit that creates the task**, the same rule as §2's decision table.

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

Two entries on that list are worth an honest score as of 2026-09-23, because "stops existing" is a
prediction and both landed sideways:

- **`--whole-archive` is gone**, but for a reason this list did not anticipate. It was expected to go
  with the overlay; it went because against FreeBSD's `libc.a` it produces a duplicate `abort` rather
  than an override, so each correction is now forced by name instead (decision-20).
- **`liborbis-compat.a` still exists**, with **nine** members where it had twelve; `build-runtimes.sh`
  asserts the count. The ones that went are the musl defects the C library took over, listed per member
  in doc-11's "What the FreeBSD libc took over". The nine that are left are platform facts rather than
  defects — fd 2 going nowhere, no `libexecinfo`, a kernel that refuses relative paths — and ORB-19 is
  what retires them one measurement at a time. The archive keeping its old name is now the misleading
  part: nothing it holds is compatibility with the predecessor.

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
  permitted with source or a written offer — we ship a pointer, which is neither.
  ⚠ **"Vendoring the tool sources closes it" was the plan and is not what happened.** ORB-26 closed the
  §6 obligation by **not shipping the objects**: `create-fself`, `create-gp4` and `readoelf` were the
  three GPL-3.0 binaries whose source the upstream tarball does not carry, and `tools/orbis-elf.py`
  (BSD-2, clean-room, doc-22) replaces all three, so `scripts/package-sdk.sh` skips them by name. That
  is a stronger answer than an offer, because it needs nothing maintained. What is left in
  `libexec/openorbis` is PkgTool.Core, which is LGPL-3.0, correctly noticed upstream, and **run rather
  than linked**, plus `libc.prx` and `libSceFios2.prx`, which are GPL-3.0 and are copied into a package
  unmodified with the licence beside them. Replacing those two is not yet anybody's task.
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

See the backlog: `bd list`, which is the live state. This paragraph is a summary and
goes stale in days; it is dated for that reason.

**As of 2026-09-23.** Phase 2 is closed. The C library is FreeBSD 11-stable's over libkernel (ORB-18,
ORB-56, ORB-57, ORB-58), gate G2 closed on it (ORB-20, decision-22), jemalloc's pages come from direct
memory (ORB-59), the GPL-3.0 Go post-link tools are replaced by `tools/orbis-elf.py` and no longer ship
(ORB-26, decision-23), a loadable module is a shared object rather than a PIE (ORB-62, decision-24), and
a libretro core runs on orbsdk after `calloc` was found not to be zeroing (ORB-63).

ORB-60 closed the same day: **132 libretro cores now resolve fully**, against 119 on musl and 106 on
2026-09-22. ⚠ The raw link count says 144 and is not comparable to any of them — going to `-shared`
removed lld's undefined-symbol gate, so 14 of the 138 the sweep called OK could not resolve their own
symbols. ORB-71 put the gate back with `-Wl,--no-undefined`.

Two audits then read the whole written record and every comment in the tree (ORB-64), and seven agents
read every documentation directory (ORB-73, decision-25, doc-23). Between them they found two live
defects — the C++ runtime's diagnostic override was dead because libc++abi calls `__abort_message` with
two underscores, and a dangling `if` made the signal handler's fatal action conditional — and filed
fourteen tasks.

ORB-74 closed after them: the sysroot carried the predecessor SDK's SDL 2.0.9 and Khronos headers beside
the portlibs' 2.32.10 and Mesa's — 89 files in both trees, not one pair identical — and only the
reachability made it a defect, since `usr/include` is the default include path and a portlib is an `-I`.
The SDK's SDL2, EGL, GLES2 and KHR are out of the sysroot, `usr/lib` takes nothing from the SDK at all,
and `orbis-portlib.sh check --all` now fails on any path the two trees share (decision-26, doc-10).

**ORB-79 is the standing goal that outlives this paragraph: orbsdk reads nothing from OpenOrbis.** Four
things are left, measured 2026-09-23. `include/orbis` — 189 headers, of which **24** are in the transitive
closure of what this tree and the four forks actually include, since the names and NIDs are already
orbsdk's in `nids/`. `src/modules/libc.prx` and `libSceFios2.prx`, shipped in every package's
`sce_module/` and **imported by no image we build** — neither appears in any `DT_NEEDED`. `PkgTool.Core`,
73.9 MB of .NET needing OpenSSL 1.1, for three operations. And a one-line `link.x` existence probe.
ORB-79.2 is the clean-room replacement of Sony's declarations, ORB-79.3 the package builder — a project,
filed whole so the goal is written down, to be split before it starts.

⚠ **ORB-79.1 closed by refuting its own premise, and the correction is the useful part.** "No image imports
the two PRXs, so they can go" was a true measurement and a wrong conclusion: a package staged without
`sce_module/` dies a millisecond after `EXEC` with `PRX_SCE_MODULE_LOAD_ERROR`, because the requirement
comes from a system module the loader pulls in on the title's behalf, resolved out of `/app0` ahead of
the system copy. An identical control package under a second title id ran fine, which is what made the
answer unambiguous. So the two PRXs cannot be dropped, and ORB-79.4 builds orbsdk's own instead — cheap,
because `orbis-elf dump` shows both are shims: 10 NIDs each, zero imports, nine of the ten NIDs shared.
ORB-26 and ORB-74 are the two already finished in this direction.

**ORB-80 came out of ORB-79.1's trace and is the largest open idea, blocked on nothing.** Every image
carries its own C library: `2048.elf` defines 343 `__je_` symbols of its own, a few-hundred-line test
module is 1,1 MB, and the smallest of 246 built core `.prx` files is 0,56 MB — a floor that is runtime,
not core. So a RetroArch session runs two allocators, two `errno`s, two locales. Publishing the runtime
as a module collapses that, and ⚠ it must be published under orbsdk's own module name, never `libc`: a
NID is computed from `name#library#module`, so module `libc` would give our `malloc` Sony's NID and let a
system module bind to FreeBSD's `FILE`. Needs a decision record first; static linking works today.

One console run on 2026-09-23 closed four: **ORB-61** (the `C` locale is UTF-8 — `fputwc 4/4, 10 bytes`
and a `std::wstring` round-tripping U+1F600; decision-27), **ORB-75** (the kernel writes FreeBSD 11's
`dirent`, three records with `d_namlen` matching), **ORB-67** and **ORB-78**. The last two ended by
refuting their own plans, which is the pattern worth noticing: `openat` on a real directory fd answers
**EPERM**, and it is the only dirfd-taking primitive libkernel exports, so `fstatat` cannot be
implemented for a real dirfd at all — and mesa's shader cache calls it with one, so its LRU eviction
silently evicts nothing. `sysconf` reports **8** cores correctly over `sysctl(CTL_HW, HW_NCPU)`, which
settles that sysctl works and contradicts `docs/survey-2026-09-20.md`; the probe's real find was that
liborbis's `orbis_sysconf` had never been called by anything.

**ORB-84 came out of asking where ORB-79.2's signatures would come from, and it changes that answer.**
Every available source is encumbered or a stub: the OpenOrbis headers are GPL-3.0, `ps4dev/ps4sdk` is
Unlicense but covers 22 of the 100 functions this tree calls and ships an empty `sce/kern.h`, and
`a0zhar/PS4-SCE` has no licence at all. So the signatures become a **tool's output** instead: a module
read off the console is a plain ELF, its SCE symbol table resolves 1343 exports to addresses against
`nids/`, and `x86jit` — ours, dual MIT/Apache — can run a function with poisoned argument registers and
report which ones it actually reads. ⚠ A static prototype was written and is wrong in a way worth
keeping: it answered arity 4 for `sceKernelStat` and 1 for `sceKernelDebugOutText`, because past the
first branch argument registers are scratch and `sceKernelStat`'s entry block is a thunk. Arity
statically is liveness on a decoded CFG; dynamically it is an observation.

⚠ **And it closes something ORB-79.2 alone would have left behind.** `nids/` carries 587 `sig` fields
whose `args_from` reads `sysroot:orbis/<header>` — derived from the OpenOrbis headers and already shipped
in the artifact under our own BSD-2-Clause. Removing `include/orbis` would not have touched them.
**Done on 2026-12-30**: Sony's prototypes in `nids/` come from the pinned orbabi alone (doc-18).

⚠ **ORB-79.2's plan was wrong twice and the second correction is the one to remember.** Extracting the
required declarations from this tree's own call sites looked like an independent source. It is not: those
call sites exist because someone read the headers being replaced, so reading the arity back out of our own
AST is laundering with an extra step. Our code gives the **scope** — which functions and fields need
declaring, a fact about our program — and a **cross-check**. Only two sources are admissible for the
content: measurement of Sony's own code, and `ps4dev/ps4sdk` under Unlicense. The task now carries a method
table saying, per fact, which one applies and whether it has been demonstrated.

The method table's cheapest row is worth naming here, because it is the only one that yields a **whole
prototype with parameter names**: some `sceKernel*` functions are thin wrappers over a FreeBSD syscall,
and `sys/kern/syscalls.master` is already in the pinned source under BSD. Proven for six of them —
`stat`, `fstat`, `munmap`, `rename`, `rmdir`, `unlink` — out of the 39 required functions libkernel owns.
⚠ The test needs BOTH passthrough and arity agreement: eight of the 39 call `getpid` early, so taking the
first syscall a function reaches would declare `sceKernelAllocateDirectMemory` as `pid_t getpid(void)`,
and it would compile.

⚠ **And a caller answers the question a callee cannot.** Every measurement so far asks what a function
READS, which gives a floor. What a caller PASSES gives a ceiling, and the two together close questions
neither closes alone — including the input-struct offsets, which are simply the writes a caller makes
before the call. Sony's own applications are callers of the whole surface and are readable:
`/system_ex/app/NPXS20001/eboot.bin` is 12 832 648 bytes of plain `elf64-x86-64` over FTP, importing
`libSceIme`, `libSceUserService` and the rest. ORB-85 finds the call sites. ⚠ **`NPXS*` only** — a retail
title would add a publisher as a rights holder, a stranger to the question, for no necessity.

Open, most consequential first:

- **ORB-69** — the twelve cores that still fail. None is a regression: every one was a link failure on
  musl too. Three kinds — a missing GL thunk in RetroArch's `ps4/orbis_gl_forward.c`, a missing portlib,
  and translation units that never compiled.
- **ORB-19** — retire the remaining corrections by making the libc do their work. Six of its seven
  platform patches are still open; ORB-59 did the allocator page source.
- **ORB-66** — the bundle licence ledger still describes the predecessor's bundle. ORB-68 — the ORB-63
  `calloc` analysis lives in a patch comment and wants a document.
- **ORB-49** — `realpath` on a *missing* file; three of four criteria are closed and `tests/g1-smoke`
  already carries the probe, so one console run finishes it.
- **ORB-35** — the `_umtx_op` A/B against Mesa. **Phase 3**: ORB-14, the vcpkg triplet, now that the C
  ABI is published.

⚠ Two earlier versions of this paragraph named an open front that was already done — ORB-50/18/20, then
ORB-60. It is a summary of a live list and it goes stale in days; `bd list` is the
answer, and this paragraph is dated for exactly that reason.

---

## 9. PlayStation 5 (Prospero) — accepted 2026-12-29

**Goal.** orbsdk builds native PS5 titles from the same sources, the same pinned LLVM and FreeBSD, and
the same repository (decision-10), as a second target. The PS4 target does not change.

Decisions are 29 to 32. Phases 5.0 to 5.2 and gate G3 are ORB-95 to ORB-101. The later phases get
tasks, and P2 to P5 get M-numbers, once G3 has passed.

### What is already known

Measured on 2026-12-29 unless a source is named. The inputs are the 13.60 dump, orbdata, and orbabi at
`14169e7`.

| fact | consequence |
|---|---|
| All 242 names that orbsdk's built runtime archives import from libkernel on PS4 are exported by PS5's libkernel, under the same NID | libc, libc++, liborbis and jemalloc should link without a new bottom half |
| Every function in orbdata's `orbsdk.list` (34) and `mesa.list` (27) is exported on PS5 | the gap is declarations and behaviour, not missing exports |
| The syscall numbers behind the calls compared are the same on both (`stat` 188, `fstat` 189, `getdirentries` 196, `mmap` 477, `fstatat` 493 and others) | consistent with a kernel from before ino64, so decision-3's FreeBSD 11.4 headers are the first candidate. ⚠ Numbers are not layouts: P2 measures those |
| The image format differs in tag numbers, segment layout and process parameters, not in kind; the NID hash and symbol names are the same (OpenProspero `docs/research/s12-format-prospero.md`, on 7.00) | `orbis-elf` gains a second output format, not a second tool |
| 639 of the 640 plain ELF images on 13.60 are in that format. The process parameters are 0x60 bytes, and 55 of 58 executables hold `0x13600007` at +0x14 | the 7.00 survey holds on 13.60, and +0x14 is the SDK version. What +0x10 means is open |
| A store title's `eboot.bin` begins with the same SELF magic as PS4's (`4f 15 3d 1d`) | the container is close to the one `make_self` writes; how close is part of P1 |

**The weak point is declarations.** orbabi's PS5 tree is much thinner than its PS4 tree:

| | `include/orbis` | `include/prospero` |
|---|---|---|
| functions declared | about 125 | about 64 |
| of `orbsdk.list` (34) | 20 | 9 |
| of `mesa.list` (27) | 6 | 2 |
| kernel error map | FreeBSD 11's numbers | empty on purpose (orbatlas decision-20) |

`libSceAgc`, the native graphics library, is in the dump but is not one of the 22 libraries orbdata
measures as a library.

### Decisions

| | question | answer | what would reverse it |
|---|---|---|---|
| A, decision-29 | Where the PS5 target lives | This repository: one `ORBSDK_TARGET=orbis\|prospero`, one sysroot, `bin/` and portlibs prefix per target, one version | the shared runtime needing a platform condition in most of its files |
| B, decision-30 | What a program sees | `__PROSPERO__` on PS5, and **neither** `__ORBIS__` nor `__PS4__`. A shared `__ORBSDK__` on both, for code that is true of both | ports needing the PS4 arm almost everywhere |
| C, decision-31 | What we deliver | An installed title. An ELF sent to a payload loader is a probe vehicle only: it runs in another process, with other rights and another start path | P1 showing that a fake-signed native title does not run |
| D, decision-32 | Where Sony's declarations come from | orbabi, pinned in `orbabi.lock`, for **both** targets. On PS5 it is the only source from the first day, so no OpenOrbis header ever reaches that sysroot | none foreseen: the alternative is GPL-3.0 headers |
| E | Baseline firmware | 13.60, the firmware orbdata measures | the test console moving to another firmware; it is on 13.60 |

### Questions for the console

| | question | method | blocks |
|---|---|---|---|
| **P1** (M8) | Does a native, fake-signed title run on our console, and what must its package contain? | First launch a native title known to work, so that the console setup is proven separately from our output. Then a minimal orbsdk image. Vary one thing at a time: `param.json`, `sce_module/`, SELF fields | everything after phase 5.2 |
| **P2** (answered, they do: doc-34) | Do `stat`, `dirent`, `kevent`, `sigaction`, `rusage`, the `pthread` types, the errno values and the page size match PS4's? | `tests/g1-smoke`'s structure probes, rebuilt for PS5 | `abi/prospero_abi.h`, phase 5.3 |
| **P3** | What does the loader do for an executable: TLS placement and alignment, `.init_array`, the entry registers, execute-only text? | doc-19's probes | the crt |
| **P4** | What do direct memory and JIT mapping allow a title? | `orbis_mmap` and `orbis_jit` probes | jemalloc's page hooks, emulator ports |
| **P5** | Can a native title submit graphics work through `sceGnm*`, or only through AGC? | One clear-screen submit through each | phase 5.5 |

Public sources describe kstuff builds that support fake-signed executables up to 13.60. They are scene
guides that disagree on versions, so P1 is a measurement and not a formality.

### Phases

**5.0 — Prove the console (M8, first half; ORB-95).** No orbsdk code. Establish deploy, launch, klog and crash
reports on the PS5, and write the counterpart of doc-4.

**5.1 — Split the target, change nothing (ORB-96).** Introduce `ORBSDK_TARGET` in `env.sh`,
`build-sysroot.sh`, `build-libc.sh`, `build-runtimes.sh`, the clang config files, the CMake toolchain
file and `package-sdk.sh`. Portlib stamps include the target.
*Done when* the PS4 sysroot hash and the products' `eboot.bin` are byte-identical to `main`'s
(`tests/sdk/check.sh --rebuild --products`).

**5.2 — The PS5 link (ORB-97 to ORB-100).** The format writer waits for the module reader; the rest can
proceed in parallel:

- `nids/prospero/`, generated from the 13.60 dump, and the import stubs made from it. Done; doc-30.
  `libSceAgc` and `libSceAgcDriver` have stubs since decision-34.
- `orbabi.lock` and its fetch script; `include/prospero` staged from it. Done; the functions the runtime
  calls and orbabi does not declare yet are in `tests/orbabi/undeclared.txt`, none of 34 at `d440cfc`.
- `orbis-elf --target prospero`: standard dynamic tags in a segment without permissions, tags
  `0x61000041`–`49`, `PT_GNU_RELRO`. This is clean-room work: the writer gets S12's tables and
  measurements of the dump, and is forbidden to read `ps5-payload-dev` (GPL-3.0) or any other fake-signing tool.
  Done; doc-32.
- A linker script and process parameters for the PS5: five loads, a 0x60-byte block, the SDK at +0x14. Done;
  doc-31.

*Done when* our dumper reads our PS5 output and a system image the same way, and a negative control
with one wrong tag fails.

**Gate G3 (ORB-101) — `hello` built by orbsdk runs as an installed native title and prints to klog.** If it does
not, stop. Decision C is reopened before any port is attempted. **Passed 2026-12-29 on 13.60**: every line arrived
through `sceKernelDebugOutText`. Descriptor 1 does not reach klog on this console (doc-29).

**5.3 — The runtime.** The libc, libc++ and `liborbis` without the IME run there since 2026-12-29 (doc-33). `g1-smoke` and `tests/libc/hello` on the console; P2 (answered: doc-34), P3 and P4 answered;
`abi/prospero_abi.h` with its own measurements. Nothing is copied from `orbis_abi.h` unmeasured. Then
the libc, libc++, jemalloc's page hooks and liborbis, with a platform condition only where a
measurement differs.

**5.4 — A title without a GPU.** Packaging through `orbis_create_pkg`, `param.json`, and SDL2 with
software rendering through VideoOut, audio, pad and the IME dialog. Each function this needs is first
declared in orbdata; the list goes there as a set, `orbsdk-prospero.list`.
Picture, sound and pad work without a GPU since 2026-12-29 (doc-35); the picture has to be written in the GPU's tile layout.
*Done when* one SDL2 example runs from one source on both consoles. Done on 2026-12-29 with `examples/sdl2`.

**5.5 — Graphics.** A separate project, not a phase to estimate now. The PS5 GPU is a different
generation from the PS4's, so mesa-ps4's kernel-interface replacement needs a second backend. It starts with P5 and with
measuring `libSceAgc` and `libSceAgcDriver` in orbdata. OpenGothic and RetroArch's GL cores wait for it.
The driver exists: mesa-ps passes its CTS list on the PS5, and `ports/orbis-mesa.recipe` builds it for both consoles.

### Work in the other repositories

| repository | needed | for |
|---|---|---|
| orbdata / orbatlas | the 25 functions of `orbsdk.list` that PS5 does not declare yet. Take each across from PS4 where the measurements agree | 5.3 |
| orbdata / orbatlas | the 14 functions PS4 does not declare yet | ORB-79.2 |
| orbdata / orbatlas | the PS5 kernel error map, once P2 has measured it | 5.3 |
| orbdata / orbatlas | VideoOut, AudioOut, Pad and UserService on PS5 | 5.4 |
| orbabi | regenerate and give orbsdk a commit to pin | 5.2 |

### Order against the PS4 work

- **ORB-79.2 and ORB-84 need rewriting before anyone picks them up.** They plan to produce the
  declarations with sigprobe, and orbabi now does that job. Decision D replaces their method, and PS4
  then loses its last GPL-3.0 headers through the same lock file.
- 5.0 and 5.1 depend on nothing open and can start now.
- ORB-14 (the vcpkg triplet) should follow 5.1, so that the triplet is written once for two targets.

### Risks

- **Everything rests on G3.** That is why 5.2 is built to the smallest thing that can answer it.
- **A working jailbreak is an input we do not control.** Keep the test console on its firmware.
- **Two targets double the console work.** Shared code is tested on both before it reaches `main`, or
  the PS4 products pay for the PS5's progress.

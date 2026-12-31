---
id: doc-20
title: >-
  FreeBSD libc and headers: the pinned source, the manifests and what is left
  out
type: specification
created_date: '2026-09-22 14:34'
updated_date: '2026-12-31 15:20'
---
ORB-18, decision-3, decision-4. The sysroot's headers and orbsdk's C library both come from FreeBSD 11. Where they come from, how the file lists are made, and what is left out and why.

## The pinned source

`freebsd.lock` pins `stable/11` at `5ed7eb0d97ba`, the branch's last commit (2023-09-11). The branch is closed, so the commit is as fixed as a release tag, and it includes the errata and security fixes made after 11.4-RELEASE (`8c639945`). Nothing newer than 11 may be used: 12.0 brought ino64 (decision-3).

`scripts/fetch-freebsd.sh` makes a sparse, blobless checkout of exactly that commit into `$ORBIS_CACHE/src/freebsd-<12 hex>` (`ORBSDK_FREEBSD` in env.sh). It checks out only the paths listed in the lock, about 60 MB. It refuses a checkout at any other commit or with local changes. `--check` verifies the checkout and downloads nothing. The source is never vendored into the repository.

## The manifests

`tools/freebsd-extract.py` runs **bmake** on FreeBSD's own `include/Makefile`, `lib/msun/Makefile` and `lib/libc/Makefile`, with the `share/mk` from the same commit. It writes three committed files:

| file | what it lists |
|---|---|
| `sysroot/freebsd-headers.txt` | `<sysroot path> <FreeBSD path>`, one header per line. `@<path>` marks a link, as `include/Makefile` installs `errno.h` → `sys/errno.h` |
| `runtime/libc/sources.txt` | the FreeBSD files `libc.a` is built from, and a header counting what was left out |
| `runtime/libc/msun-sources.txt` | the same for `libm.a` (ORB-57) |

The lists are therefore FreeBSD's own, not a hand copy. bmake is a maintainer tool (`brew install bmake`), passed `WITHOUT_NIS`, `WITHOUT_HESIOD`, `WITHOUT_NS_CACHING`, `WITHOUT_SYMVER` and `WITHOUT_TESTS`. The build reads only the manifests. `--check` regenerates all three and fails if any differs from what is committed. `tests/libc/check.sh` runs it and skips the step when bmake is absent.

Two traps the tool avoids:
- `src.opts.mk` reads `WITHOUT_<X>`. An `MK_<X>=no` on the command line is silently ignored.
- Some libc sources are generated under another name: `gdtoa_*.c` link to `contrib/gdtoa`, `cancelpoints_sem*.c` to `gen/sem*.c`, `C99_Exit.c` to `stdlib/_Exit.c`, and `subr_acl_nfs4.c` is a copy of `sys/kern/`. The manifest names the original, and meson compiles it.

## The headers

`scripts/build-sysroot.sh` installs the manifest into `build/freebsd-include`. It generates `osreldate.h` from `sys/sys/param.h`, as `include/mk-osreldate.sh` does, and then applies `sysroot/patches/freebsd/*.patch`.

Kernel header directories: only `bsm`, `net`, `netinet`, `netinet6`, `sys` and `vm` are taken, plus `machine` (`sys/amd64/include`), `machine/pc` and `x86`. The drivers, file systems and network stacks the console does not expose are left out. Of the `include/` subdirectories, only `arpa`, `protocols` and `xlocale` are taken. `rpc` and `rpcsvc` are left out (SunRPC and NIS; `rpcb_prot.h` needs rpcgen), and so is `gssapi`. `math.h` and `fenv.h` come from `lib/msun`.

Each patch cites the measurement behind it. `abi/check.sh` reverses each patch on a copy of the headers and requires the matching assertion to fail.

| patch | why |
|---|---|
| 0001 `machine/param.h` PAGE_SHIFT 14 | the kernel's page is 16 KiB (ORB-31) |
| 0002 `pthread.h` PTHREAD_STACK_MIN 16384 | the kernel refuses smaller stacks (ORB-44) |
| 0003 `sys/errno.h` ENODATA 9919 | Linux/XSR code needs the name; 9919 is libc++'s own fallback value (ORB-47) |
| 0004 `math.h` INFINITY/NAN only if undefined | clang's `<float.h>` defines them too; the redefinition warning breaks `-Werror` |
| 0005 `sys/cdefs.h` `_Alignof` not a macro in C++ | FreeBSD defines `_Alignof(x)` as a function-like macro, and clang has an `_Alignof` of its own in C++. libc++'s C++03 branch defines `_LIBCPP_ALIGNOF(...)` as `_Alignof(__VA_ARGS__)` and calls it with a template-id, so the comma inside the template argument list splits the macro's arguments and `<type_traits>` fails to compile at `-std=c++98`. One of the four defects only a console-era rebuild found (decision-22), and the cause of seven of ORB-60's regressed libretro cores |
| 0007 `sys/_cpuset.h` CPU_MAXSIZE 128 | libkernel's processor sets have 16 bytes, not 32 (doc-8) |

FreeBSD is the third of the sysroot's four header layers, under orbsdk's own and liborbis's and above the SDK's non-libc directories; doc-10 has the layers and the trap in merging them.

Every correction written for musl that FreeBSD already gets right was deleted: `bits/alltypes.h`, `signal.h`, `limits.h`, the `sys/` fillers, `xlocale.h`, `pthread_np.h`, `malloc_np.h`, `math.h`.

The two header-level interposers were deleted as well — they could not coexist with a libc that defines the real functions: the `sysctl`/`sysctlbyname` inline stubs in `sys/sysctl.h`, and the `#define sysconf orbis_sysconf` in `unistd.h`. They reported six CPUs where musl said one. That policy has to come back inside the libc (ORB-19).

A third was renamed rather than deleted: `sys/umtx.h`, orbsdk's own `_umtx_op` for Mesa, became `orbis_umtx.h`, which nothing included; it was removed on 2026-12-31. Mesa now reaches libkernel's `_umtx_op` through FreeBSD's `sys/umtx.h`. The A/B between the two is ORB-35, and Mesa's build is ORB-58.

## The libc build

`runtime/libc/meson.build` reads `sources.txt` and builds `libc.a` through `orbis-clang` with the shipped cross file. It compiles against the sysroot's headers, so `build-sysroot.sh` runs first. `scripts/build-libc.sh` builds in `build/libc` and copies the archives into the sysroot.

Flags are `lib/libc/Makefile`'s for amd64 — the `-D` list, `-fexceptions` (its CANCELPOINTS_CFLAGS), its `-Wno-*` list plus two warnings clang 22 turns on and FreeBSD's clang 10 did not — and the per-file exceptions it asks for (`-fno-strict-aliasing` for gdtoa, `-fwrapv` for `localtime.c`, `-DYY_BUF_SIZE=1024` for the name-service lexer). yacc/lex (`-p/-P _nsyy`) run at build time.

Three include-path facts that are not FreeBSD's:
- `lib/libc/Makefile`'s `-I${SRCTOP}/include` is left out, because the public headers are the sysroot's, patched.
- The msun and libutil directories go in with `-idirafter`, so that `lib/msun/src/math.h` does not shadow the patched one.
- `runtime/libc/include` holds empty `rpc/rpc.h` and `rpcsvc/yp*.h`. FreeBSD includes them unconditionally and uses them only under `#ifdef YP`. The `rpc.h` stand-in includes `<sys/un.h>`, because `getaddrinfo.c` relies on the real one doing so.

Left out of `lib/libc`:

| part | why |
|---|---|
| `sys`, `amd64/sys`, `x86/sys` and the 386 generated syscall stubs | the syscall bottom; libkernel's exports replace it (ORB-56) |
| `rpc`, `xdr`, `yp`, `net/rcmd.c`, `net/rcmdsh.c` | SunRPC, NIS, rsh |
| `net/sctp_sys_calls.c` | SCTP; libkernel exports none of its syscalls |
| `gmon` | profiling |

The files left out because a definition here would shadow libkernel's — the pthread and `dl*` stubs, `tls.c`, `errno.c`, `stack_protector*.c` and the rest — are doc-21's list.

`nls` was in that table until ORB-58 and is now built: libc++'s `messages` facet references `catopen`,
`catgets` and `catclose`, which are `nls/msgcat.c`.

`libm` is FreeBSD's `lib/msun`, from `msun-sources.txt` (the same tool, the same bmake), with msun's own `-I` list and `-ffp-exception-behavior=maytrap`.

`libstdthreads` is FreeBSD's `lib/libstdthreads` — five files, C11 `<threads.h>` over pthreads — added in ORB-58 and listed in `runtime/libc/meson.build` rather than through a manifest, because there is nothing to compute. Its `threads.h` ships beside the library rather than in `include/`, so `scripts/build-sysroot.sh` copies that one header by hand. decision-20 says why the platform has to provide it: without it, two libraries in one program each grow a private copy and the link fails on duplicate `mtx_init`.

Result on 2026-09-22: 704 libc sources (703 before `nls`) and 236 for libm, no errors, and two clean builds byte-identical. Re-counted from the manifests on 2026-09-23 (`grep -c '^[^#]'`): unchanged. doc-10 has the order of the build.

## Patches to the pinned source

`runtime/libc/patches/*.patch`, one file each:

| patch | why |
|---|---|
| 0001 `stdlib/exit.c` | `__isthreaded` starts at 1 (doc-21) |
| 0002 jemalloc's generated `jemalloc_internal_defs.h` | `LG_PAGE` 14 and no `vm.overcommit` sysctl (decision-19). ⚠ Read the patch's own header: the `#undef` of the sysctl macro does **not** change `os_overcommits`, which `pages_boot()` leaves false either way; `LG_PAGE` was the fix |
| 0003 `gen/opendir.c` | **every `opendir` on this console failed with EPERM and no program could list a directory**, because `opendir` asks `statfs` whether it is on a union mount and treats an unanswerable question as a failure of the whole call. There are no union mounts here. Measured with `tests/g1-smoke` on 2026-09-22 (`dir iter 0 entries, error Operation not permitted`); one of decision-22's four console-only defects, and doc-21 draws the general lesson |
| 0004 `src/pages.c`, jemalloc's page source | three weak hooks — `__orbsdk_pages_map`, `__orbsdk_pages_unmap`, `__orbsdk_pages_owned` — so a program can serve jemalloc's chunks out of **direct memory**, the larger of the two budgets and one `mmap(MAP_ANON)` cannot reach. A weak reference nothing defines reads as 0, so a libc linked without a provider takes exactly the path it took before. `runtime/libc-fixes/src/orbis_mmap.cpp` is the provider, and doc-11 has why the hooks were needed at all. ⚠ The commit hook **must refuse a decommit**: reporting success for one is what stopped `calloc` zeroing (ORB-63, derivation in doc-26) |
| 0005 `locale/utf8.c` | drops `static` from the five `_UTF8_*` converters so that 0006's static initialiser can name them. Nothing else; the names are in the implementation's reserved namespace |
| 0006 `locale/none.c` | **the `C` locale is UTF-8** (decision-27). FreeBSD's is single-byte — `_none_wcrtomb` refuses any `wchar_t` above `UCHAR_MAX` with EILSEQ — and `setlocale` cannot fix it on this console: `C.UTF-8` needs `/usr/share/locale` and dies at LC_COLLATE before LC_CTYPE, while `setlocale(LC_ALL, "C")` and `("")` are no-ops. This file's two static initialisers ARE the platform's encoding. ⚠ Encoding only: `_DefaultRuneLocale`'s `__runetype` has 128 entries and no ext ranges, so `iswalpha` and `wcwidth` still answer 0 and -1 above U+00FF |
| 0007 `stdlib/cxa_thread_atexit_impl.c` | the destructors of `thread_local` objects run without asking the loader, which does not answer (doc-33, section 4) |
| 0008 `jemalloc_FreeBSD.h` | no initial-exec model for malloc's thread-local variables, which a loaded module cannot have (decision-24) |
| 0009 `resolv/res_init.c` | the DNS servers come from `sceNetGetDnsInfo`; see "Names and sockets" |

⚠ **A patched header needs more than a patched source.** A patched source is compiled from a copy in the build tree, and that is all. But jemalloc's headers include each other by bare name (`#include "jemalloc_internal_defs.h"`), which the compiler resolves next to the including file, so a patched file alone on the include path is never reached — and the build looks correct while nothing changed. `patches/stage-headers.sh` therefore copies the whole `contrib/jemalloc/include` tree at configure time and patches the copy. The mistake cost four console runs on 2026-09-22; the tell was `arena_maxrun` printing `0x1f3000`, which is `chunksize - map_bias * 4 KiB`.

`-Djemalloc_debug=true` (`scripts/build-libc.sh --jemalloc-debug`) builds a second archive in `build/libc-debug` without `MALLOC_PRODUCTION`, so jemalloc's assertions are on. `tests/libc/hello/build.sh --jemalloc-debug` links against it.

## Names and sockets

Measured on both consoles on 2026-12-31, with a program that tried each step of a lookup:

| step | PlayStation 4 | PlayStation 5 |
|---|---|---|
| `/etc/resolv.conf`, `/etc/hosts`, `/etc/nsswitch.conf` | missing | missing |
| `sceNetGetDnsInfo(servers, 0)`, without `sceNetInit` | 2, two IPv4 addresses | 2, two IPv4 addresses |
| `socket` with `SOCK_CLOEXEC` | refused, EPROTONOSUPPORT | works |
| `getaddrinfo`, with a server that answers | 15 ms | 6 ms |
| `fcntl(F_GETFD)` | refused, EINVAL | refused, EINVAL |
| `fcntl(F_SETFL, O_NONBLOCK)` on a socket; on a pipe | refused, EACCES; works | refused, EACCES; works |
| `setsockopt(SOL_SOCKET, 0x1200)`, Sony's `SO_NBIO` | works, and `F_GETFL` has `O_NONBLOCK` | the same |

Patch 0009 asks the console for the servers when there is no `resolv.conf`. The resolver does this once for each thread,
so a thread that asked for a name without a network does not see a network that comes later. The servers are those of the
console's network settings: when they do not answer, a lookup fails after about 45 seconds, and Sony's own resolver fails
as well (0x804101e2).

`runtime/libc-fixes/src/orbis_socket.c` has the rest. `fcntl` and `ioctl(FIONBIO)` set `SO_NBIO` where the kernel refuses
them. Close-on-exec is always set, because a title cannot start a program. On the PlayStation 4 the driver links with
`--wrap=socket` and `--wrap=socketpair`: libkernel has these functions under one name only, so a function of ours with the
same name could not call them. `accept4` and `pipe2` are for both consoles, whose kernels have neither.

## History: what the libc needed from outside at the end of ORB-18

⚠ **A snapshot from when only the headers and the top half existed. Every line of it is now
supplied** — ORB-56 built the syscall bottom out of libkernel's exports (doc-21), ORB-57 brought in
jemalloc, and `tests/libc/check.sh` now links the whole archive with `--no-undefined` against the
import stubs. Kept because it is the measurement that scoped those two tasks, and because the shape of
the list — how much of a libc is syscalls and how little is anything else — is the argument decision-4
rests on.

162 symbols were referenced and not defined, and all but a handful were syscalls (ORB-56): the
`_`-prefixed and `__sys_` wrappers, the `__libc_interposing`/`__libc_sigaction` seam, `_umtx_op`,
`sysarch`, `amd64_set_fsbase`, `.cerror`, `getcontext`/`setcontext`, and the ksem, acl and mac calls.
The handful: `environ` and `__progname`, which libkernel exports; the allocator entry points ORB-57
brought in (`malloc`, `calloc`, `realloc`, `free`, `posix_memalign`, `__je_bootstrap_*`); `_Block_copy`,
for the `*_b` sort variants; and the linker's own `_DYNAMIC`.

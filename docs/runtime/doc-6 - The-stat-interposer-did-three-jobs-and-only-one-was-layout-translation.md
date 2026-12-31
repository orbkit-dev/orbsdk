---
id: doc-6
title: 'The stat interposer did three jobs, and only one was layout translation'
type: specification
created_date: '2026-09-21 09:38'
updated_date: '2026-09-23 10:08'
---
**A member is not the job its name describes; it is every symbol it defines.** Read this before
removing any override from the link.

⚠ The mechanisms below are the musl era and none survive: `orbis_stat.o`, `liborbsdk-transitional.a`
and the `--whole-archive` span all went in ORB-58 and decision-20, and `stat`/`lstat`/`fstat` are the
FreeBSD libc's over libkernel now. The document is kept for the rule, which outlived its subject, and
for the ORB-45 record of what the SDK's musl did with `struct stat`.

## The rule, in today's form

A member of `liborbsdk-overrides.a` is pulled in because a `-Wl,-u,<name>` names one of its symbols
(decision-20). So removing an override means removing that name from the `OVERRIDE` array in
`scripts/build-sysroot.sh` — and **every other symbol that member defined then falls through to
whatever comes next on the link line.** Before you remove one:

1. List what the member defines: `llvm-nm --defined-only`.
2. For each name, find out what replaces it — another member, the C library, a shared library, or
   nothing.

The list is short enough to read now, which is the only improvement; the trap is identical. ORB-19,
which retires these overrides one at a time, is where it will be sprung if anywhere.

⚠ **And the converse, found live in ORB-64:** `orbis_abort_report.c` defined `abort_message` while
libc++abi 22 calls `__abort_message`, so the override had never been reached at all. A name that is
*almost* right binds to nothing and reports nothing.

## What sprang it (ORB-1 4b, hardware, 2026-09-21)

`orbis-compat/src/orbis_stat.cpp` was known as "the stat interposer" and existed for layout
translation: the SDK's headers declared a 32-bit `mode_t`, the kernel uses 16, so every field after
`st_mode` sat at the wrong offset. It did two other things, and neither is translation:

| job | how | needed once the header is right? |
|---|---|---|
| translate the kernel's layout into the SDK's | `translate(raw, out)` in `stat`, `fstat` | **no** — proven by runs 3-6 |
| provide the only working `lstat` and `fstatat` | the SDK's `libc.a` has `fstatat` set `errno = 78` (ENOSYS) and return -1 unconditionally, and `lstat` tail-calls it | **yes** |
| anchor relative paths for `stat` | `orbis::anchorPath(path, ...)` before `sceKernelStat` (orbis_stat.cpp:160-162) | **yes** |

The third is why it matters. The kernel refuses relative paths; `orbis_paths.o` anchored them for
`open`, `unlink`, `rename` and `remove`. If `stat` is not anchored the same way, a file written through
a relative `open` cannot be found through the same relative name. The source said so at line 160:
*"an anchor that covered only opens would write saves the load menu reports as missing."*

The narrow build dropped `orbis_stat.o` because its translation would have corrupted the now-correct
layout. On hardware: OpenGothic ran, rendered, reached Khorinis at a stable frame rate — and its load
menu showed **no save games**. They had been written through an anchored `open` and were looked for
through an unanchored `stat`, which the kernel refused. `lstat` and `fstatat` broke at the same time,
silently, because nothing in that path happened to need them.

**Why the test did not catch it:** the G1 smoke test checked `std::filesystem::file_size` on an
**absolute** path, which needs neither anchoring nor `lstat`. It tested the call the change was about
instead of every symbol the removed member defined. It now exercises the relative, `lstat` and
`fstatat` paths as well.

**The fix** was `sysroot/transitional/orbis_stat_paths.cpp` (`orbis_stat_narrow.cpp` until
decision-16): `orbis_stat.o` with the translation removed and the other two jobs kept — `stat` anchors
and calls `sceKernelStat` straight into the caller's buffer; `lstat` is `stat`, since the filesystems a
title reads have no symlinks; `fstatat` handles an absolute path or `AT_FDCWD` and keeps ENOSYS
otherwise; `lstat64`/`fstatat64` are aliases, because naming them instead would pull in the musl
members that define them weak and duplicate `lstat`. It was linked inside the overlay's
`--whole-archive` span so its definitions won over `libc.a`'s. The save games reappeared.

## The SDK's musl read struct stat itself (ORB-45, 2026-09-22)

Read off `llvm-objdump -dr` of each member of the SDK's `libc.a`: where the `struct stat` buffer sits in
the frame and which offsets from it the code reads. The wide layout and the kernel's agree on `st_dev`
(0x00), `st_ino` (0x04) and the low 16 bits of `st_mode` (0x08); everything after differs. With the
interposer these calls were translated into the layout they expected; without it they got the kernel's.

**`__map_file` is the one that mattered.** It read `st_size` at **+0x50** (rsp+0x58 against a buffer at
rsp+0x08) as the `mmap` length and as `*size` — and +0x50 is the kernel's `st_blocks`. It is reached
through `catopen` (RetroArch) and `__tz`, so it loaded timezone data at a wrong length. Replaced by
`runtime/libc-fixes/src/orbis_map_file.c` in `liborbsdk-transitional.a`.

Harmless, and why:

- `st_mode & S_IFMT` only, at 0x08 in both layouts: `fdopendir`, `getspnam_r` (no `/etc/shadow`),
  `glob`. `glob` pulls `fnmatch`, a 16-bit-wide member, which became a `libc16` object like `regcomp`.
- `st_dev`/`st_ino` only, both at agreeing offsets: `ftok` (no SysV IPC here),
  `get_current_dir_name` (`$PWD` vs `.`), `realpath` (compares two stats), `ttyname_r` (no tty).
- the return value and `errno` only: `mktemp`, `tempnam`, `tmpnam`.
- `nftw` reads `st_dev`, `st_ino`, `st_mode` and hands the buffer to the callback, which reads it with
  orbsdk's headers — the same layout.

`realpath` is harmless for the layout but resolves through `readlink("/proc/self/fd/N")`, which the
console lacks, so the smoke test measures it (reached from Mesa's `u_dl.c`). An earlier comment in
`sysroot/headers-narrow` (later `sysroot/headers/bits/alltypes.h`) said narrowing the header "neither
helps nor harms" these members; that was wrong — removing the interposer harms them. They are fixed by
replacing the C library, not by any header (decision-18).

## What ORB-58 settled

With FreeBSD's `lib/libc` over libkernel:

- **No layout translation is left anywhere.** The C library and the headers are the same FreeBSD 11,
  and `stat`, `lstat` and `fstat` are libkernel's exports writing the kernel's own struct.
  `orbis_stat_paths.cpp` and `orbis_map_file.c` are deleted, and with them
  `liborbsdk-transitional.a`.
- **The `libc16` objects are deleted too**: `wchar_t` is 32-bit in both languages and the libc's wide
  functions agree, so `fnmatch` and `regcomp` need no renamed copy.
- **What survives is the part that was never about layout: path anchoring**, in
  `runtime/libc-fixes/src/orbis_paths.cpp`, because the kernel still refuses a relative path and
  `getcwd` still answers EPERM (re-measured 2026-09-22 on the new libc, ORB-19). Until 2026-12-31 only `open`, `unlink`,
  `rename`, `stat` and `lstat` did it, so `std::filesystem::create_directory` failed on a relative path that `open`
  accepted. Now every call of the C library that takes a path does: also `mkdir`, `rmdir`, `access`, `chmod`,
  `truncate`, `utimes`, `fchmodat` and `utimensat`.
- **`chdir` and `getcwd` work since 2026-12-31**, in the same file. The kernel answers EPERM to `chdir`, and Sonic 3 A.I.R. ended
  there at its start, because it goes to the directory of its program. `chdir` now keeps the directory for the functions above,
  after it took `.` and `..` out of the path and checked that the directory is there. The directory is the program's: a module
  that brings its own copy of the C library has its own.
  `pathconf` is beside them, because `std::filesystem::current_path` asks it for the longest path before it calls `getcwd`.
- The smoke test's `stat_rd` line no longer calls `__map_file`, which was musl's internal. It opens the
  file, reads `st_size` with `fstat` and maps that many bytes — the same question, asked of the C
  library that is actually there.

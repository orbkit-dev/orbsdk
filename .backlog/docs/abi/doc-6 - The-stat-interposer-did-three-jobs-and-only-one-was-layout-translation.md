---
id: doc-6
title: 'The stat interposer did three jobs, and only one was layout translation'
type: specification
created_date: '2026-09-21 09:38'
updated_date: '2026-09-21 14:00'
---
Measured on hardware 2026-09-21 during ORB-1 4b. Read this before removing any member of the
predecessor overlay, because the lesson generalises: **a member is not the job its name describes;
it is every symbol it defines.**

## What orbis_stat.o actually did

`orbis-compat/src/orbis_stat.cpp` was known as "the stat interposer", and its reason for existing
was layout translation: the SDK's headers declare a 32-bit `mode_t`, the kernel uses 16 bits, so every
field after `st_mode` sits at the wrong offset. The interposer read the kernel's raw buffer and
translated it into the header's layout.

It also did two other things, and neither is translation:

| job | how | needed once the header is right? |
|---|---|---|
| translate the kernel's layout into the SDK's | `translate(raw, out)` in `stat`, `fstat` | **no** — proven by runs 3-6 |
| provide the only working `lstat` and `fstatat` | the SDK's `libc.a` has `fstatat` set `errno = 78` (ENOSYS) and return -1 unconditionally, and `lstat` tail-calls it | **yes** |
| anchor relative paths for `stat` | `orbis::anchorPath(path, ...)` before `sceKernelStat` (orbis_stat.cpp:160-162) | **yes** |

The third is why it matters. The kernel refuses relative paths. `orbis_paths.o` anchors them for
`open`, `unlink`, `rename` and `remove`. If `stat` is not anchored the same way, a file written through
a relative `open` cannot be found through the same relative name. The source already said so, at
line 160: *"an anchor that covered only opens would write saves the load menu reports as missing."*

## What happened when it was removed

The narrow build (ORB-1 4b) removed `orbis_stat.o` from the link because its translation would have
corrupted the now-correct layout. On hardware: OpenGothic ran, rendered, reached Khorinis at a stable
frame rate — and its load menu showed **no save games**. They had not been deleted. They were written
through an anchored `open` and looked for through an unanchored `stat`, which the kernel refused.

`lstat` and `fstatat` were broken at the same time, silently, since nothing in that path happened to
need them.

## The fix

`sysroot/transitional/orbis_stat_paths.cpp` (orbis_stat_narrow.cpp until decision-16) is `orbis_stat.o` with the translation removed and the
other two jobs kept:

- `stat` anchors the path with `orbis::anchorPath` and calls `sceKernelStat` straight into the
  caller's buffer — no scratch buffer, no translation, because the layout is now the kernel's;
- `lstat` is `stat`, as before: there are no symlinks on the filesystems a title reads;
- `fstatat` handles an absolute path or `AT_FDCWD` and keeps ENOSYS otherwise, as before;
- `lstat64` and `fstatat64` are aliases, because musl defines them weak in the same members as its
  own `lstat`/`fstatat` and naming them would pull those members in and duplicate `lstat`.

It is built by `scripts/build-runtimes.sh` into `liborbsdk-transitional.a` and linked
inside the overlay's `--whole-archive` span by the sysroot link (`cmake/orbsdk.cmake`, doc-10; before ORB-38 by the kit-wrapping `cmake/orbsdk-runtimes.cmake`), so its definitions win
over `libc.a`'s. It static-asserts the kernel's 16-bit `mode_t`. Since decision-16 that is the only ABI orbsdk has. It dies
with the C library change (decision-4), which does cwd tracking, `lstat` and `fstatat` natively.

After the fix, the save games reappeared.

## Why the test did not catch it

The G1 smoke test checked `std::filesystem::file_size` on an **absolute** path. That goes through
`stat` and needs neither anchoring nor `lstat`, so it passed with the member removed. It tested the
call the change was about instead of every symbol the removed member defined.

**Rule for removing a member of an archive linked `--whole-archive`:** list every symbol it defines
(`llvm-nm --defined-only`), and for each one find out what replaces it — another member, libc.a, a
shared library, or nothing. For `orbis_stat.o` the answers were: `stat` → libkernel (fine, but loses
anchoring); `fstat` → musl then libkernel (fine); `lstat`, `fstatat` → libc.a's ENOSYS stubs (broken).
The smoke test now exercises the relative, lstat and fstatat paths as well.

## Still wrong, and known

Several of the SDK's prebuilt `libc.a` members call `stat` and read the fields themselves, compiled
with the wide layout: `__map_file`, `fdopendir`, `ftok`, `get_current_dir_name`, `getspnam_r`, `glob`,
`mktemp`, `nftw`, `realpath`, `tempnam`, `tmpnam`, `ttyname_r`. With the interposer, their `stat`
calls were translated into the layout they expect. Without it they receive the kernel's layout and
read fields at the wrong offsets.

Those reading only `st_mode` are unaffected — it is at 0x08 in both layouts and every test of it masks
with `S_IFMT`. Those reading `st_size` or the timestamps are not. **`__map_file` is the one that
matters**: it sizes an `mmap` from `st_size`, which it now reads from 0x50, where the kernel keeps
`st_blocks`. It is used to load timezone data. An earlier comment in `sysroot/headers-narrow` (now `sysroot/headers/bits/alltypes.h`) said
narrowing the header "neither helps nor harms" these members; that was wrong — removing the
interposer harms them. They are fixed by replacing the C library, not by any header.

## Verdicts, member by member (ORB-45, 2026-09-22)

Read off `llvm-objdump -dr` of each member of the SDK's `libc.a`: where the `struct stat` buffer sits
in the frame, and which offsets from it the code reads. The wide layout and the kernel's agree on
`st_dev` (0x00), `st_ino` (0x04) and the low 16 bits of `st_mode` (0x08); everything after differs.

| member | reads | verdict |
|---|---|---|
| `__map_file` | `st_size` at +0x50 (rsp+0x58 against a buffer at rsp+0x08) as the `mmap` length and `*size` | **wrong**: +0x50 is the kernel's `st_blocks`. Replaced by `runtime/libc-fixes/src/orbis_map_file.c` in `liborbsdk-transitional.a`. Reached through `catopen` (RetroArch) and `__tz` |
| `fdopendir` | `st_mode & S_IFMT` | harmless |
| `ftok` | `st_ino` (16 bits), `st_dev` | harmless; SysV IPC is not on this console |
| `get_current_dir_name` | `st_dev`, `st_ino` of `$PWD` and `.` | harmless |
| `getspnam_r` | `st_mode & S_IFMT` | harmless; there is no `/etc/shadow` |
| `glob` | `st_mode & S_IFMT` | harmless. It pulls `fnmatch`, a 16-bit wide member: now a `libc16` object like `regcomp` |
| `mktemp`, `tempnam`, `tmpnam` | the return value and `errno` only | harmless |
| `nftw` | `st_dev`, `st_ino`, `st_mode`; hands the buffer to the callback | harmless: the kernel fills it and the callback reads it with orbsdk's headers, the same layout |
| `realpath` | `st_dev`, `st_ino` to compare two stats | harmless for the layout; it resolves through `readlink("/proc/self/fd/N")`, which the console lacks, so the smoke test measures it (reached from Mesa's `u_dl.c`) |
| `ttyname_r` | `st_dev`, `st_ino` | harmless; there is no tty |

The smoke test's `stat_rd` line checks `__map_file`'s size against the file's, and runs `realpath` and
`glob` on `/data`.

## What ORB-58 settled (2026-09-22)

The table above is about the SDK's musl, which is gone. With FreeBSD's `lib/libc` over libkernel:

- there is no layout translation left to do anywhere: the C library and the headers are the same
  FreeBSD 11, and `stat`, `lstat` and `fstat` are libkernel's exports writing the kernel's own struct.
  `orbis_stat_paths.cpp` and `orbis_map_file.c` are **deleted**, and with them
  `liborbsdk-transitional.a`.
- the `libc16` objects are deleted too: `wchar_t` is 32-bit in both languages and the libc's wide
  functions agree, so `fnmatch` and `regcomp` need no renamed copy.
- what survives is the part that was never about layout: **path anchoring**, in
  `runtime/libc-fixes/src/orbis_paths.cpp`, because the kernel still refuses a relative path and
  `getcwd` still answers EPERM (measured again on 2026-09-22 with the new libc, ORB-19).
- the smoke test's `stat_rd` line no longer calls `__map_file`, which was musl's internal. It opens the
  file, reads `st_size` with `fstat` and maps that many bytes — the same question asked of the C
  library that is actually there.

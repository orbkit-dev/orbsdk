---
id: doc-29
title: 'Working with the PS5 console: services, launch, and reading klog'
type: guide
created_date: '2026-12-29 13:10'
updated_date: '2026-12-30 12:00'
---
**Status: measured on one PS5 on firmware 13.60, on 2026-12-29, with two titles orbsdk did not build and with
orbsdk's own `tests/prospero-hello`.**

The PS4 counterpart is doc-4. This is the first half of measurement M8 (ORB-95).

## 1. The setup it was measured on

| part | version | how it is known |
|---|---|---|
| firmware | 13.60 | nexHEN's boot log |
| homebrew enabler | nexHEN v1.10 build 80 | its daemon's log |
| kernel patches for fake-signed images | kstuff-ng, the copy inside nexHEN; its version is not logged | nexHEN's boot log: `Firmware 13.60, using kstuff-ng` |
| folder titles on the home screen | ShadowMountPlus, running; the console holds a 1.7beta12 payload | process list in klog; payload manifest |
| klog server | klogsrv, running; the console holds a v0.9 payload | the same |

The exploit is not persistent: after a reboot the setup has to be started again. **Do not update the
firmware.** The console also holds a payload called kstuff-lite 1.11, which is not the one in use.

## 2. Services

| port | what | verified |
|---|---|---|
| 2121 | FTP, anonymous, the whole file system | listed and read |
| 3232 | klog, as a stream over TCP | recorded |
| 9021 | ELF loader | open; nothing was sent |
| 9090 | nexHEN's package installer | open; nothing was sent |

    nc <console> 3232 | tee <file outside the repository>

klogsrv sends what the kernel logs from the moment of connecting, so start recording before the launch.
⚠ A recording holds user and device identifiers. It stays out of the repository; numbers and single lines
are what is committed.

## 3. A native title is a folder

A folder at `/data/homebrew/<title id>/` with these files appears on the home screen without a package:

    eboot.bin
    sce_module/libc.prx
    sce_sys/param.json
    sce_sys/icon0.png

`orbis_create_app` in CMake makes this folder, and `tools/deploy.sh --app <folder>` copies it (doc-12).

ShadowMountPlus registers it under `/user/app/<title id>/`, which holds a copy of `sce_sys` and a
`mount.lnk`. A folder is the shortest way to a first launch, because no package writer is needed. Whether a
`.pkg` made by us installs is a separate question, and nothing here answers it.

In `param.json`, `requiredSystemSoftwareVersion` and `sdkVersion` were both zero in a title that runs, and
`applicationDrmType` was `free`.

**Two container magics are accepted.** Two titles that both run begin differently:

| title | first four bytes of `eboot.bin` |
|---|---|
| Yamagi Quake II | `4f 15 3d 1d`, the magic PS4's SELF has |
| FileDen | `54 14 f5 ee` |

What the second magic stands for is not known here.

**The containers, measured.** Read on 2026-12-29 from the `eboot.bin` of the two titles above. The first 16 KB
of five more titles in `/data/homebrew` have the same shape; those five were not launched for this document.

| field | value |
|---|---|
| bytes 4 to 11 | `00 01 01 12 01 01 00 00`, as on the PS4 |
| header size; metadata size | `0x560`; `0x510` in Quake II, `0x610` in FileDen |
| entries, flags | 12, `0x22` |
| entry flags, digest and data | `0x110004` + `0x200000` for each pair, and `(segment << 20) + 0x2804` |
| segments with an entry pair | the five `PT_LOAD`, then the file-only segment `0x6fffff00` (the path) |
| digest bytes | 32 per 16 KB block, all zero |
| program authority id, type | `0x3100000000000002`, 1 |
| app version, firmware version | 0, 0 |
| after the last entry's data | the bytes of segment `0x6fffff01`, directly after the path's, outside the file size field |

The file size field is the end of the path's data, rounded up to 16.

⚠ These titles may all come from one toolchain. What they share is known to be accepted, and is not known to be
required. The program headers and tags are also those of the system images (doc-31), which are independent.
The container's fields have no second source.

**Their images** are `FE10` with `EI_OSABI` 9 and `EI_ABIVERSION` 2, and have the 14 program headers of doc-31.
Beyond that:

- The process parameters are 0x60 bytes. The SDK version at `+0x14` is `0x02000009` and the word at `+0x10` is
  `0x08050001`. So a title may name an SDK far older than the console's firmware.
- `DT_INIT` is `0x20` and `DT_FINI` `0xc0`, both in the code segment. `DT_DEBUG` and `0x61000011` are present
  and 0.
- The constructor array tags hold an address in the RELRO segment, and size 0 (one title: 0x18 for
  `DT_INIT_ARRAYSZ`).
- Both import from `libSceLibcInternal`, and both ship `sce_module/libc.prx`.
- The file name in the path segment is `eboot.elf`.

## 4. What a launch looks like

    [SceLncService] launchApp(<title id>)
    [KERNEL] INFO: launch bigapp: category 0x00000000, container 1
    [Syscore App] createApp <title id>
    <pid> EXEC /app0/eboot.bin [user], vm#1, dmem#1 abi=native category=native_game <...>

**The `EXEC` line is the proof that the kernel accepted the image**, and `abi=native` that it runs as a PS5
title rather than in PS4 compatibility. It came about one second after `launchApp`.

Neither title printed a line of its own between `EXEC` and its end. So it is not known whether a native
title's stdout reaches klog, which doc-4 takes for granted on the PS4. The first orbsdk image has to
answer that, and needs a second sign of life in case it does not.

## 5. What an end looks like

Three ends were recorded, and none is a crash.

**The title quits by itself** (Quake II, from its own menu):

    [SceLncService] sceApplicationExitSpawn3(<app id>)
    Terminating pid=<pid>
    # process pid=<next pid>, SceSysCore.elf calls exit() exit_value=ffffffff.
    pid <next pid> (SceSysCore.elf), uid 0: exited on signal 12
    [Syscore App] processSpawn() error: 0x80aa001a
    [AppMgr] Exit spawn failed : 0x80aa001a ELF path=exit

⚠ The errors and signal 12 are part of a **normal** exit. They belong to the next process, which the system
starts to replace the title with an image named `exit`; there is none. Compare the pid with the one on the
`EXEC` line before reading them as a crash. This was seen once, in one title; a title that returns from
`main` may end differently.

**The user closes it from the PS menu:**

    [SceLncService] KillApp() appId={<app id>} is requested from <app id>
    [SceLncService] Completed suspending <title id>
    [Syscore App] Kill process: <pid> => 0

**Another title is started over it:** `Start suspending`, then `BlockingKill()`, then `Kill App`, with no
`KillApp() ... is requested` line.

The pid is decimal in kernel lines and hexadecimal in `[Syscore App]` lines: 1312 is `0x520`.

## 6. orbsdk's own title

`tests/prospero-hello` ran on the fourth launch. The three before it are what a title needs:

| launch | what was new | result |
|---|---|---|
| 1 | the first image | accepted (`EXEC`), stopped in `libkernel` before the entry point |
| 2 | heap size and mode in the libc parameters | the same place |
| 3 | the import `Need_sceLibcInternal` | stopped later: `PRX_SCE_MODULE_LOAD_ERROR`, no `/app0/sce_module` file |
| 4 | `sce_module/libc.prx`, orbsdk's own stub | runs to its last line |

- **`sceKernelDebugOutText` reaches klog; `sceKernelWrite` to descriptor 1 does not.** Every line was sent to both,
  18 arrived, all from the first. On the PS4 both do (doc-4). The C library of orbsdk sends 1 and 2
  to the debug channel itself (doc-33).
- `sce_module/libc.prx` is enough. The PS4 also insists on `libSceFios2.prx`. The stub was loaded, and the line its
  `module_start` prints was not seen.
- Replacing a file in the title's folder takes effect at the next launch. The `fingerprint` in a crash report is the
  build id, so it tells which build ran.
- `argv[0]` is empty. The executable is at `0x400000`.

**A crash report** begins with `# A user thread receives a fatal signal` and gives the signal or exception, the
registers, a backtrace, and each module with its address range and fingerprint. The console deletes its memory dump
afterwards.

**`sceKernelVirtualQuery` accepts `0x48` bytes and writes all of them.** For a flexible mapping of `0x24000` bytes at
`0x20001c000`, protection 3, named `orbsdk-g3`:

start at `0x00`, end at `0x08`, protection at `0x18`, flags `0x11` at `0x20`, the name from `0x21`. doc-33 section 3 has
what each field means.

**A title that returns 0 from `main` leaves no crash report**, on both consoles (doc-38). Until 2026-12-30 it left one with
`SIGSYS`.

## 7. Many small writes to a file are slowed down

**Buffer a log before writing it to `/data`.** The Vulkan CTS flushed its log after every element, which made about 700 small
`sceKernelWrite` calls per second. For about 30 s that worked. Then one write in every 0.96 s blocked for about 0.5 s, and of
56 s of the run 46 s were file writes. With one flush for each test, all 1148 tests ran in 25 s; before that they took 20
minutes. Measured on 2026-12-30.

Where the limit is was not measured, neither for the number of calls nor for their size.

A program that uses the GPU also has to give the system a point where it may suspend it (doc-36, section 3).

## 8. Still open

- Whether a `.pkg` written by us installs.
- Which fields of `param.json` are needed. Ours has `0x0` for both versions.

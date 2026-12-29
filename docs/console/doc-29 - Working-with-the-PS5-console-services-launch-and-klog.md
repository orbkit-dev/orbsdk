---
id: doc-29
title: 'Working with the PS5 console: services, launch, and reading klog'
type: guide
created_date: '2026-12-29 13:10'
updated_date: '2026-12-29 13:10'
---
**Status: measured on one PS5 on firmware 13.60, on 2026-12-29, with titles orbsdk did not build. Two
things are still open: what a crash looks like, and whether a title's stdout reaches klog.**

The PS4 counterpart is doc-4. This is the first half of measurement M8 (`plan.md` section 9, ORB-95).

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

Bytes 4 to 14 are the same in both. What the second magic stands for is not known here. ORB-99 can start from
the first form, because `make_self` already writes that magic.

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

## 6. Still open

- What a crash report of a native title looks like. No title crashed. The first orbsdk image can fault on
  purpose after its last line, as `tests/g1-smoke` does.
- Whether stdout reaches klog (section 4).
- How a title ends when `main` returns.
- Whether a `.pkg` written by us installs.

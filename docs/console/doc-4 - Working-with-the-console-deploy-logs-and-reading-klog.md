---
id: doc-4
title: 'Working with the console: deploy, logs, and reading klog'
type: guide
created_date: '2026-09-21 07:33'
updated_date: '2026-12-30 12:00'
---
How a build gets onto the PlayStation 4, how its output gets back, and how to read what comes back.
Every rule was learned rather than assumed — the first G1 runs on 2026-09-21, and the crash reports
since.

## 1. Deploy: FTP to /data/pkg, then a person installs and launches

FTP on **port 2121**; packages go to **`/data/pkg`** and nowhere else — the console installs only
from there.

    tools/deploy.sh --pkg <file.pkg> --name <what>-<title-id>-<tag>-<HHMM> [--host <ip>] [--also <local>:<remote>]

It lands as `/data/pkg/<name>-YYYYMMDD.pkg`, so that name is the only thing on the console saying
which build it is: name the build. (The kit's `scripts/ps4/deploy.sh` until ORB-41.)

It **verifies by reading the size back** from the console's listing rather than trusting lftp's exit
status — in the predecessor tree, every artefact check that trusted a status code eventually reported
success over a failure. Size is not freshness: three packages built on three different days once came
out at exactly 109117440 bytes, and freshness is the build script's job. An `--also` file under 1 MiB
is fetched back and compared byte for byte instead — except a SELF, because GoldHEN's FTP decrypts a
`.prx` or `eboot.bin` on the way back, so only its size can be checked. That decryption is a limitation
here and a measurement tool in rule 5.

Installing and launching is **manual**, on the console; there is no host-initiated launch path yet
(ORB-10, M3). Two consequences for anything written to run there:

- **Every run costs a person getting up.** Design a test to answer every question it can in one run.
  Report, do not assert-and-stop: a program that exits at its first failure answers one question per
  round trip.
- **Uploading does not replace what is installed.** Under a title id already installed, the old
  binary runs until the new package is installed over it. `deploy.sh` warns about this; when a result
  looks impossibly unchanged, rule it out first.

## 2. Logs: klog, and only klog

Programs log to **stdout**, which this console routes to **klog**, and nothing writes log or result
files to `/data`: such a file shows only what the program wrote before it died, has to be fetched
separately, and goes stale silently between runs. klog carries the program's output and the kernel's
crash reports in one stream.

    tools/logs.sh klog       GoldHEN's klog over TCP 3232, including the lines from before main
    tools/logs.sh [<name>]   the /data/*.log files a title wrote, over FTP

Both land in `build/ps4-logs/`; the maintainer may also capture klog console-side and paste it in.
Lines carry a syslog priority prefix, which is how to recognise them, and the host's arrival time:

    09:26:53.347 <118>orbsdk G1 smoke, libc++ 220108, variant: the sysroot's link

**Make the output self-describing.** A klog excerpt is routinely read out of context, pasted hours
later beside other runs, so its first line should say which build produced it — version, variant,
what was left out. The G1 smoke test compiles that in with `-DG1_VARIANT`, from `build.sh --label`.

A file written to `/data` as **test input** is fine — the G1 smoke test writes a 4096-byte probe file
so that it has something to measure `file_size` against. The rule is about where *results* go.

**A klog timestamp is when the line arrived, not when it was written.** klog can deliver a burst
late, and every line in it then carries the arrival time. On 2026-09-21 hello logged
`malloc_usable_size` and then, 16.6 s later by the timestamps, `thread census`; a second run showed
4 ms, and an unrelated `[SceShellCore] Libc Heap Status` line carried the same millisecond as the
late burst — that is the tell. A gap between two klog lines is not a measurement of the program: take
`sceKernelGetProcessTimeCounter` inside it and print the difference.

## 3. SIGSYS after the last line is this console's normal exit

Every clean exit from `main()` is followed by a kernel crash report:

    # A user thread receives a fatal signal
    #
    # signal: 12 (SIGSYS)
    # thread name: eboot.bin

**Expected, and not a failure of the program.** Judge a run by the lines before it: if it printed its
last line — the G1 smoke test ends with `done` — and then this appears, the run succeeded.

What *is* a failure: a crash report **before** the final line; **any signal other than SIGSYS**; or no
final line at all. One deliberate exception, opt-in: under `-DG1_PAGE_PROBE` the smoke test provokes
a write fault after `done`, and a SIGSEGV right after `page probe` is the answer — 16 KiB pages.

The mechanism is a hypothesis, not a measurement: likely the exit path issuing a system call the
process may not make, since the `syscall` instruction may only be issued from libkernel's own text
here. Nothing depends on it; settling it belongs in `abi/measure/` with a probe.

## 4. A crash report with named fields is ours, and si_addr is rip

`rip`, `rsp`, `addr`, `trapno`, `stack code:` — those lines come from liborbis's signal handler
(`runtime/liborbis/src/orbis_boot.cpp`), not from the kernel. Three things decide how to read them:

- **`si_addr` is `rip` for a `SIGBUS` from a non-canonical address, and the faulting address for a page fault** (doc-34,
  both measured on 2026-12-29). The first was seen in RetroArch on 2026-09-23: `si_addr` was `0x96113d`, exactly
  `mc_rip`, and `mc_addr` was 0. Reading it the other way cost a console run in ORB-63. The report names which anchor
  agreed.
- **The field names are calibrated at run time, not compiled in.** The handler finds the mcontext by
  searching the context words for the `mc_cs`/`mc_ss` pair (0x43, 0x3b). Since orb-misc.8
  the sysroot's header has the kernel's layout too (doc-34), so a program can use `uc_mcontext`. The report says where it found
  it (`mcontext at ctx[N]`); failing that it dumps 64 raw words, and the word inside a loaded
  module's text range is `rip`.
- **The stack scan is the call chain; the backtrace is not.** Every image here is built
  `-fomit-frame-pointer`, so `backtrace()` returns exactly one frame, the handler's own — measured
  2026-09-23 on a SIGBUS in `ralloc_free`. The `stack code:` lines are the words above `rsp` that look
  like code in this image, newest first: candidate return addresses, false positives included. A wrong
  candidate costs a glance; a missing chain costs a console run.

**No module base appears in that report, by design**: once the handler survives the signal the process
does not die, so the kernel writes no dump. Subtract the base yourself — libretro-common's `dylib.c`
logs each core's `retro_run` address at load for exactly this, and that symbol's address in the `.elf`
is the other half.

## 5. The console is a measurement source, and GoldHEN's decryption is what makes it one

The same behaviour that rule 1 treats as a limitation — **GoldHEN's FTP decrypts a SELF on the way out**,
so a `.prx` or `eboot.bin` read back never matches what was sent — makes the platform's own modules
readable. A file fetched from `/system/common/lib/` arrives as a plain SELF, and
`tools/orbis-elf.py dump` reads it: program headers, the SCE dynamic tags, `DT_NEEDED`, the export and
import libraries, every NID.

```sh
lftp -p 2121 -u anonymous, "$ORBSDK_CONSOLE" \
     -e "lcd <scratch>; get /system/common/lib/libc.sprx; bye"
python3 tools/orbis-elf.py dump <scratch>/libc.sprx
```

**No install, no launch, no person getting up.** This is the cheapest kind of console measurement there
is, and rule 1's "every run costs a person" does not apply to it — which is the reason to reach for it
first.

What it answered on 2026-09-23 (ORB-79.1, ORB-79.4): why a package with no `sce_module/` dies at `EXEC`
naming `libSceFios2.prx`, when no image orbsdk builds imports Fios2. Nine modules fetched and dumped, and
exactly one needs it —

    libc               libkernel.prx libSceFios2.prx libSceLibcInternal.prx libSceSysmodule.prx
    libSceSysmodule    libkernel.prx libSceLibcInternal.prx
    libkernel          libSceLibcInternal.prx libSceGnmDriver.prx

— so the chain is: the shipped `sce_module/libc.prx` stub takes the name `libc` and imports nothing; take
it away and Sony's `libc.sprx` loads instead, and *that* needs `libSceFios2.prx` from `/app0`. A
dependency graph, read from the host, for a question that looked like it needed a console run.

Uses beyond that one: which modules exist at all on this firmware, which library a NID belongs to
(`orbis-nids.py` bootstraps its database from exactly this shape, doc-18), and whether an export orbsdk
expects is really there.

⚠ **What comes back is Sony's binary, and it stays out of the repository.** Fetch into the scratch
directory, measure, and let it go; what is committed is the number that was read, in a task or a
document. The measurement is durable, the file is not ours to carry.

⚠ **It cannot answer what only a running process can.** A module's declared dependencies are not the
loader's behaviour: `libc.sprx` naming `libSceFios2.prx` does not say the loader will insist on finding
it in `/app0` rather than beside it in `/system/common/lib`. That part came from a package that failed on
hardware against a control package that did not. Read the graph first; it narrows what the run has to
answer, and it does not replace it.

## 6. A program that uses the GPU has to say when a frame is complete

The system stops the GPU only where the program called `sceGnmSubmitDone`. If the program never does, closing it from the
menu ends in a crash report, seen on 2026-09-20 and again on 2026-12-29:

    ### Can't suspend pid:<pid>. submitDone() is not called. <numbers>
    # exception: 0xa0d0c00a (CPU_FAULT_SUBMITDONE_TIMEOUT_IN_SUSPEND_ASYNC)

With the call, the system suspended the program in 99 ms. Measured on 2026-12-29 with a program written for this:

- The call takes about 14 us, and small work finishes sooner after it: one small submission took 75 us until the program saw its
  end, and 903 us without the call.
- The next submission waits until the GPU has finished the earlier work. With the call after each of eight fills of 128 MiB, a
  submission took 985 us, against 15 us without it. So call it once for a frame, not after each submission.

The numbers are from the Mesa work's recordings `ps4-submitdone-1.log` and `ps4-submitdone-2.log`, which stay outside the
repository. The Mesa fork does it since commit `4fb02e37677`. The PlayStation 5 has another call for this, `sceAgcSuspendPoint`
(doc-36, section 3).

## Related

- `tests/g1-smoke/build.sh` — builds, packages and deploys the G1 smoke test; `--label` names the
  variant in the klog header, `--tag` the file that lands on the console.
- ORB-10 (M3) — a host-initiated launch path, which would remove the manual step in rule 1.
- ORB-21 — CI on hardware, which depends on ORB-10 and on this document staying true.
- doc-18 — NIDs and the database bootstrapped from the console's own modules, which is rule 5 at scale.

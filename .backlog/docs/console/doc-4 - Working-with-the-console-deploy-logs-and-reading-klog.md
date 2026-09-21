---
id: doc-4
title: 'Working with the console: deploy, logs, and reading klog'
type: guide
created_date: '2026-09-21 07:33'
updated_date: '2026-09-21 15:54'
---
How a build gets onto the PlayStation 4, how its output gets back, and how to read what comes back.
Three rules, each learned rather than assumed. Established 2026-09-21 during the first G1 runs.

## 1. Deploy: FTP to /data/pkg, then a person installs and launches

The console listens for FTP on **port 2121**. Packages go to **`/data/pkg`** and nowhere else — the
console installs only from there.

    ../orbis-porting-kit/scripts/ps4/deploy.sh --pkg <file.pkg> --name <short> --host <console-ip>

`deploy.sh` uploads with lftp and **verifies by reading the size back** rather than trusting the
transfer's exit status. That is deliberate: in the predecessor tree, every artefact check that
trusted a status code eventually reported success over a failure. Note what the read-back does *not*
prove — size is not freshness; three different packages built on three different days once came out
at exactly 109117440 bytes. Freshness is the build script's job.

Installing and launching is **manual**: the maintainer does it on the console. There is no
host-initiated launch path yet — that is ORB-10 (M3).

Two consequences follow for anyone writing something to run there:

- **Every run costs a person getting up.** Design a test to answer every question it can in one run.
  Report, do not assert-and-stop: a program that exits at its first failure answers one question per
  round trip.
- **The same title id replaces nothing until it is installed.** Uploading a new package under a title
  id that is already installed changes nothing on its own; the old binary runs until the new package
  is installed over it. `deploy.sh` warns about this. When a result looks impossibly unchanged, this
  is the first thing to rule out.

## 2. Logs: klog, and only klog

Programs log to **stdout**, which this console routes to **klog**. Nothing writes log or result files
to `/data`.

klog is the one stream that carries everything: the program's own output, and the kernel's crash
reports. A result file on `/data` shows only what the program managed to write before it died, has to
be fetched separately, and silently goes stale between runs. klog does none of that.

Lines arrive with a syslog priority prefix, which is how to recognise them:

    09:26:53.347 <118>orbsdk G1 smoke, libc++ 220108, variant: without orbis_cv_fix.o

The maintainer captures klog; captures land in
`../orbis-porting-kit/build-ps4-logs/ps4-YYYYMMDD-HHMMSS/`, and the relevant part is pasted into the
conversation. Do not try to fetch results from the console over FTP.

**Make the output self-describing.** A klog excerpt is routinely read out of context, pasted hours
later beside other runs. The first line should say what build produced it — version, variant, which
shims were removed. The G1 smoke test compiles its variant in with `-DG1_VARIANT` for exactly this.

A file written to `/data` as **test input** is a different thing and is fine — the G1 smoke test
writes a 4096-byte probe file so that it has something to measure `file_size` against. The rule is
about where *results* go, not about touching the filesystem.

## 3. Reading klog: SIGSYS after exit is normal

Every clean exit from `main()` on this console is followed by a kernel crash report:

    # A user thread receives a fatal signal
    #
    # signal: 12 (SIGSYS)
    # thread name: eboot.bin

**This is expected and is not a failure of the program.** Judge a run by the lines before it. If the
program printed its last line — the G1 smoke test ends with `done` — and then this appears, the run
succeeded.

What *is* a failure:

- a crash report **before** the program's final line, which means it died partway;
- a crash report with **any signal other than SIGSYS**;
- no final line at all.

The mechanism is not established. The likely one is that the exit path issues a system call the
process is not permitted to make — the syscall instruction may only be issued from libkernel's own
text on this platform — but that is a hypothesis, not a measurement, and nothing here depends on it.
If it ever needs settling, it belongs in `abi/measure/` with a probe, not in this document.

## Related

- `tests/g1-smoke/build.sh` — builds, packages and deploys the G1 smoke test; `--without <member.o>`
  drops one overlay member so a run tests our implementation rather than the overlay's.
- ORB-10 (M3) — a host-initiated launch path, which would remove the manual step in rule 1.
- ORB-21 — CI on hardware, which depends on ORB-10 and on this document staying true.

## klog timestamps are when a line arrived, not when it was written

klog can deliver a burst of lines late, and every line in the burst then carries the arrival time. On 2026-09-21, hello logged `malloc_usable_size` and then, 16.6 s later by the timestamps, `thread census`. A second run showed 4 ms. An unrelated `[SceShellCore] Libc Heap Status` line carried the same millisecond as the late burst, and that is the tell. A gap between two lines of a klog is not a measurement of the program. To time something on the console, take `sceKernelGetProcessTimeCounter` inside the program and print the difference.

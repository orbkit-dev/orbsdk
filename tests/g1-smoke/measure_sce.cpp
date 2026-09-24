/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * ORB-88: the layouts of Sony's OWN structures, read back from what Sony's own modules write.
 *
 * measure_structs.cpp does this for seventeen kernel structures and has never been pointed at an
 * Sce one, although the eight layouts ORB-79.2 still needs are all Sce. The difference matters:
 * every other method tried on 2026-09-23 gives a bound or fails outright — sigprobe on the callee
 * gives an arity floor, sigprobe on a caller is blocked by PT_SCE_RELRO (ORB-87), the variadic
 * prologue answers only variadic-or-not, and debug strings do not reach these modules at all. This
 * one runs the real function on the real console and reads what it actually wrote, which is exact.
 *
 * ⚠ NOTHING HERE ASSERTS. Every line reports what it saw. A layout becomes an assertion in
 * abi/orbis_abi.h only after a person has read the numbers, because a probe that fails the run on a
 * number it invented is worse than one that prints it.
 */
#include <cerrno>
#include <cstdarg>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <setjmp.h>
#include <signal.h>
#include <sys/mman.h>
#include <unistd.h>

extern "C" {
/* ⚠ DECLARED HERE, NOT INCLUDED. These are deliberately our own declarations rather than
 * <orbis/...>, because this file's whole purpose is to measure what the headers claim. Including
 * the thing under test would make the measurement circular, and an over-declared arity is safe on
 * x86-64 SysV anyway — the callee ignores what it was not given. The call sequence (init, then the
 * real user id, then open) is the one the RetroArch fork already runs on hardware; the constants
 * are the console's own error codes. */
int32_t scePadInit(void);
int32_t scePadOpen(int32_t userId, int32_t type, int32_t index, const void* param);
int32_t scePadGetHandle(int32_t userId, int32_t type, int32_t index);
int32_t scePadClose(int32_t handle);
int32_t scePadReadState(int32_t handle, void* data);
int32_t sceUserServiceGetLoginUserIdList(void* list);
/* ⚠ MEASURED 2026-09-23, FIRST RUN: without this, sceUserServiceGetLoginUserIdList answers
 * 0x80960002 = NOT_INITIALIZED and writes nothing, so the control failed and every probe below it
 * skipped. That is the control doing its job — it refused to let a run produce numbers — but the
 * cause was mine: the RetroArch fork calls this in frontend/drivers/platform_orbis.c:528, not in the
 * joypad driver I read the sequence out of. The pad path needs a real user id, so this comes first. */
int32_t sceUserServiceInitialize(const void* params);

/* ABI-8 and ABI-9 targets, all declared here rather than included, for the reason above: this file
 * measures what the headers claim, so including them would make it circular. Over-declaring arity is
 * safe on x86-64 SysV. Every one of these resolves against a stub in the sysroot — checked with
 * llvm-nm over nids/ before a line of this was written, because a target that cannot link is a target
 * that wastes a console run. */
int32_t sceKernelGetAppInfo(int32_t pid, void* out);
int32_t sceKernelVirtualQuery(const void* addr, int32_t flags, void* out, size_t outSize);
int32_t sceVideoOutOpen(int32_t userId, int32_t type, int32_t index, const void* param);
int32_t sceVideoOutClose(int32_t handle);
int32_t sceVideoOutGetFlipStatus(int32_t handle, void* status);
int32_t sceSysmoduleLoadModule(uint16_t id);
int32_t sceSysmoduleIsLoaded(uint16_t id);
int32_t sceKeyboardInit(void);
int32_t sceKeyboardOpen(int32_t userId, int32_t type, int32_t index, const void* param);
int32_t sceKeyboardClose(int32_t handle);
int32_t sceKeyboardReadState(int32_t handle, void* state);
int32_t scePadSetLightBar(int32_t handle, const void* color);
int32_t scePadSetVibration(int32_t handle, const void* param);
int32_t sceImeDialogInit(const void* param, const void* extended);
int32_t sceImeDialogTerm(void);
int32_t sceImeDialogGetResult(void* result);
int32_t sceKernelGetSystemSwVersion(void* version);
}

namespace {

constexpr int32_t kPadPortTypeStandard = 0;
constexpr int32_t kUserIdInvalid       = -1;
constexpr int32_t kPadAlreadyOpened    = (int32_t)0x80920004;

void say(const char* fmt, ...) {
  char    buf[640];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  if (n < 0) return;
  if (n > (int)sizeof(buf) - 1) n = sizeof(buf) - 1;
  buf[n] = '\n';
  (void)!write(1, buf, (size_t)n + 1);
}

/* ⚠ TWO FILLS, AND THAT IS THE POINT. measure_structs.cpp fills with 0xAA alone and says so: a byte
 * the callee writes with 0xAA itself reads as untouched, so its extent is a lower bound. Running the
 * same call over 0xAA and then over 0x55 removes that: a deterministic value cannot equal both, so a
 * byte untouched in BOTH runs was genuinely not written. The only case this still misses is a byte
 * whose value differs between the two calls, which a timestamp or a counter would do — and that
 * shows up as a byte written in one run and not the other, which is printed rather than hidden. */
constexpr unsigned char FILL_A = 0xAA;
constexpr unsigned char FILL_B = 0x55;
constexpr size_t        kBuf   = 4096;

struct Extent {
  size_t first;    /* first byte written, kBuf if none  */
  size_t last;     /* one past the last byte written    */
  size_t holes;    /* runs of untouched bytes inside    */
  size_t holebyte; /* total untouched bytes inside      */
  size_t only_a;   /* written in the 0xAA run only      */
  size_t only_b;   /* written in the 0x55 run only      */
};

/* ⚠ `from` EXISTS FOR ONE CASE AND MUST NOT BE USED TO FLATTER A RESULT. A call whose first field is
 * an IN parameter has bytes we wrote ourselves, and counting those as "written" would manufacture a
 * clean write from offset 0 — which is exactly the claim that then gets recorded as the structure's
 * size. Skipping them is honest; RENUMBERING the report so [8, L) reads as [0, L-8) is not, and the
 * offsets below stay in the buffer's own coordinates for that reason. ORB-93. */
Extent extent_of(const unsigned char* a, const unsigned char* b, size_t n, size_t from = 0) {
  Extent e{n, 0, 0, 0, 0, 0};
  bool   in_hole = false;
  for (size_t i = from; i < n; ++i) {
    const bool wa = a[i] != FILL_A, wb = b[i] != FILL_B;
    if (wa && !wb) ++e.only_a;
    if (wb && !wa) ++e.only_b;
    if (wa || wb) {
      if (i < e.first) e.first = i;
      e.last  = i + 1;
      in_hole = false;
    }
  }
  for (size_t i = e.first; i < e.last; ++i) {
    const bool w = a[i] != FILL_A || b[i] != FILL_B;
    if (!w) {
      ++e.holebyte;
      if (!in_hole) { ++e.holes; in_hole = true; }
    } else {
      in_hole = false;
    }
  }
  return e;
}

void report(const char* tag, const Extent& e, int32_t rc_a, int32_t rc_b, const char* want) {
  if (e.last == 0) {
    say("sce.%-9s rc %d/%d, NOTHING written in 4096 bytes   <- %s", tag, rc_a, rc_b, want);
    return;
  }
  /* ⚠ A hole is reported as a hole and never named padding. An untouched byte inside the written
   * range may be padding, or a field the call had no value for this time. Those are not the same
   * thing and nothing here can tell them apart. */
  say("sce.%-9s rc %d/%d, wrote [%zu, %zu) = %zu bytes; %zu hole(s) totalling %zu bytes;"
      " %zu byte(s) in the 0xAA run only, %zu in the 0x55 run only   <- %s",
      tag, rc_a, rc_b, e.first, e.last, e.last - e.first, e.holes, e.holebyte, e.only_a, e.only_b,
      want);
}

/* ⚠ THE OFFSETS, NOT JUST THE COUNT. A byte written in one run and not the other is what a timestamp
 * or a counter looks like, and a count of them cannot be followed up by anybody reading the log. This
 * prints where they are, bounded so one runaway target cannot flood klog. */
void unstable_offsets(const char* tag, const unsigned char* a, const unsigned char* b, size_t n,
                      size_t from = 0) {
  char line[512];
  int  m = snprintf(line, sizeof(line), "sce.%-9s unstable at:", tag);
  int  shown = 0;
  for (size_t i = from; i < n && shown < 40; ++i) {
    const bool wa = a[i] != FILL_A, wb = b[i] != FILL_B;
    if (wa != wb) {
      m += snprintf(line + m, sizeof(line) - (size_t)m, " %zu(%s)", i, wa ? "AAonly" : "55only");
      ++shown;
    }
  }
  if (shown) say("%s%s", line, shown == 40 ? " ...(truncated at 40)" : "");
}

void hexdump(const char* tag, const unsigned char* b, size_t n) {
  char line[400];
  for (size_t off = 0; off < n; off += 32) {
    int m = snprintf(line, sizeof(line), "sce.%-9s %04zx: ", tag, off);
    for (size_t i = off; i < off + 32 && i < n; ++i)
      m += snprintf(line + m, sizeof(line) - (size_t)m, "%02x%s", b[i], (i % 8) == 7 ? "  " : " ");
    say("%s", line);
  }
}

/* Fill, call, fill the other way, call again, and report. The call is a lambda so that a probe with
 * its own setup reads the same as one without. */
template <class Call>
Extent two_fills(const char* tag, unsigned char* buf, Call&& call, const char* want,
                 bool dump = false, size_t from = 0) {
  memset(buf, FILL_A, kBuf);
  const int32_t rc_a = call(buf);
  unsigned char snapshot[kBuf];
  memcpy(snapshot, buf, kBuf);
  memset(buf, FILL_B, kBuf);
  const int32_t rc_b = call(buf);
  const Extent  e    = extent_of(snapshot, buf, kBuf, from);
  report(tag, e, rc_a, rc_b, want);
  if (e.only_a || e.only_b) unstable_offsets(tag, snapshot, buf, e.last, from);
  /* Bounded on purpose: klog costs roughly 10 ms a line on this console, so a 4096-byte dump per
   * target would spend a minute of the run on bytes nobody reads. The written extent is the fact; 128
   * bytes past its start is enough to see the shape. */
  if (dump && e.last) hexdump(tag, snapshot, e.last < 128 ? ((e.last + 31) & ~size_t(31)) : 128);
  return e;
}

/* ---------------------------------------------------------------- the fault question (ORB-88 AC4)
 *
 * ⚠ THIS IS THE ONE THAT CAN KILL THE PROCESS, WHICH IS WHY IT RUNS LAST AND WHY IT IS ASKED AT ALL.
 * Measuring an INPUT structure means finding where the callee stops READING, and the only lever for
 * that is a page it may not touch. On this console a fault is not a return value — it ends the
 * process with the report doc-4 describes. So before any sweep is written, one call has to answer:
 * does a Sce function handed a buffer that runs into a PROT_NONE page return an error, or does it
 * fault? Both answers are useful and only one of them is survivable in a loop.
 *
 * The handler and siglongjmp are the same shape check_mcontext_layout() in main.cpp already runs on
 * hardware, so the recovery path itself is not the thing being tested here. */
sigjmp_buf       g_fault_jmp;
volatile int     g_faulted;
volatile void*   g_fault_addr;

void fault_handler(int, siginfo_t* si, void*) {
  g_faulted    = 1;
  g_fault_addr = si ? si->si_addr : nullptr;
  siglongjmp(g_fault_jmp, 1);
}

void pad_page_boundary_probe(int32_t handle, size_t known_extent) {
  if (handle <= 0 || known_extent == 0) {
    say("sce.fault   skipped: no pad handle or no measured extent to place against");
    return;
  }
  /* 16 KiB pages, measured (ORB-31). Two of them, the second made unreadable, and the buffer placed
   * so that its last 4 bytes fall past the boundary. */
  const size_t page = 16384;
  unsigned char* p  = (unsigned char*)mmap(nullptr, page * 2, PROT_READ | PROT_WRITE,
                                           MAP_PRIVATE | MAP_ANON, -1, 0);
  if (p == MAP_FAILED) { say("sce.fault   mmap failed errno %d", errno); return; }
  if (mprotect(p + page, page, PROT_NONE) != 0) {
    say("sce.fault   mprotect PROT_NONE failed errno %d", errno);
    munmap(p, page * 2);
    return;
  }
  unsigned char* buf = p + page - (known_extent - 4); /* last 4 bytes are past the boundary */

  struct sigaction sa{}, old_segv{}, old_bus{};
  sa.sa_sigaction = fault_handler;
  sa.sa_flags     = SA_SIGINFO;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGSEGV, &sa, &old_segv) != 0 || sigaction(SIGBUS, &sa, &old_bus) != 0) {
    say("sce.fault   sigaction failed; not attempting the boundary call");
    munmap(p, page * 2);
    return;
  }

  g_faulted = 0;
  int32_t rc = 0x7FFFFFFF;
  if (sigsetjmp(g_fault_jmp, 1) == 0) {
    rc = scePadReadState(handle, buf);
    say("sce.fault   scePadReadState over a buffer 4 bytes short of a PROT_NONE page RETURNED"
        " rc 0x%08x   <- so it validates or stops short; an input probe can binary-search safely",
        (unsigned)rc);
  } else {
    say("sce.fault   scePadReadState over a buffer 4 bytes short of a PROT_NONE page FAULTED at %p"
        "   <- the write is unchecked; an input probe must catch the signal every time, and a sweep"
        " that does not will end the process (doc-4)",
        (void*)g_fault_addr);
  }
  sigaction(SIGSEGV, &old_segv, nullptr);
  sigaction(SIGBUS, &old_bus, nullptr);
  munmap(p, page * 2);
}


/* ------------------------------------------------------ ABI-9: where does the callee stop READING?
 *
 * An input structure has no writes to measure, so the lever is a page it may not touch. Place the
 * struct so that exactly N of its bytes are readable and everything past them is PROT_NONE; if the
 * callee reads past offset N-1 it faults. Faulting is monotonic in N — it faults while N is below the
 * read extent and stops once N reaches it — so the boundary is a binary search.
 *
 * ⚠ EVERY PROBE RUNS INSIDE THE HANDLER. Measured 2026-09-23: scePadReadState does not validate its
 * buffer, it faults, and the run survives only because SIGSEGV is caught and siglongjmp unwinds. One
 * unguarded call ends the process and loses the whole run (doc-4).
 *
 * ⚠ AND THE ANSWER IS A FLOOR, NOT A SIZE. A callee reads the fields the path it took needs. Running
 * the same search over several value sets and reporting which N each produced is the measurement; a
 * single N is one path's high-water mark. That is why the caller loops over fills.
 */
struct Probe { bool faulted; int32_t rc; const void* fault_addr; };

template <class Call>
Probe probe_at_boundary(unsigned char* page_lo, size_t page, size_t n, unsigned char fill,
                        Call&& call) {
  unsigned char* structp = page_lo + page - n;
  memset(structp, fill, n);
  g_faulted    = 0;
  g_fault_addr = nullptr;
  int32_t rc   = 0x7FFFFFFF;
  if (sigsetjmp(g_fault_jmp, 1) == 0) {
    rc = call(structp);
    return Probe{false, rc, nullptr};
  }
  return Probe{true, rc, (const void*)g_fault_addr};
}

/* Log every probe, not only the answer: a search whose intermediate steps are invisible cannot be
 * checked by anybody, and a non-monotonic sequence is the signal that the fault is not about the
 * boundary at all. */
template <class Call>
void read_extent_search(const char* tag, unsigned char fill, Call&& call) {
  const size_t   page = 16384;
  unsigned char* p    = (unsigned char*)mmap(nullptr, page * 2, PROT_READ | PROT_WRITE,
                                             MAP_PRIVATE | MAP_ANON, -1, 0);
  if (p == MAP_FAILED) { say("sce.%-9s fill 0x%02x: mmap failed errno %d", tag, fill, errno); return; }
  if (mprotect(p + page, page, PROT_NONE) != 0) {
    say("sce.%-9s fill 0x%02x: mprotect PROT_NONE failed errno %d", tag, fill, errno);
    munmap(p, page * 2);
    return;
  }

  struct sigaction sa{}, old_segv{}, old_bus{};
  sa.sa_sigaction = fault_handler;
  sa.sa_flags     = SA_SIGINFO;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGSEGV, &sa, &old_segv) != 0 || sigaction(SIGBUS, &sa, &old_bus) != 0) {
    say("sce.%-9s fill 0x%02x: sigaction failed; not probing", tag, fill);
    munmap(p, page * 2);
    return;
  }

  /* The control comes first and it is the one that says whether the search means anything: with the
   * whole 4096 readable, a fault cannot be about the boundary. */
  const size_t kMax = 4096;
  Probe        hi   = probe_at_boundary(p, page, kMax, fill, call);
  say("sce.%-9s fill 0x%02x N=%zu: %s rc 0x%08x%s   <- control: at the maximum a fault is NOT about"
      " the page boundary",
      tag, fill, kMax, hi.faulted ? "FAULTED" : "returned", (unsigned)hi.rc,
      hi.faulted ? " at " : "");
  if (hi.faulted) {
    say("sce.%-9s fill 0x%02x: the control faulted at %p, so no boundary search is meaningful here",
        tag, fill, hi.fault_addr);
  } else {
    /* ⚠ WHAT A HEALTHY CALL ANSWERS, captured before anything faults. MEASURED 2026-09-24 why this is
     * needed: siglongjmp unwinds out of a fault WITHOUT releasing whatever the library was holding.
     * libScePad takes a lock (its own `ScePadLock` string), the fault happened inside it, and every pad
     * call afterwards returned ORBIS_KERNEL_ERROR_EDEADLK 0x8002000b — so the search reported a floor of
     * 2 bytes derived entirely from deadlocked returns. A probe that does not fault is evidence ONLY if
     * it answered what a healthy call answers. */
    const int32_t healthy = hi.rc;
    Probe lo = probe_at_boundary(p, page, 1, fill, call);
    say("sce.%-9s fill 0x%02x N=1: %s rc 0x%08x", tag, fill, lo.faulted ? "FAULTED" : "returned",
        (unsigned)lo.rc);
    if (!lo.faulted) {
      if (lo.rc == healthy)
        say("sce.%-9s fill 0x%02x: no fault with 1 readable byte and the SAME rc 0x%08x as the"
            " control — this call read at most 1 byte of the structure on this path",
            tag, fill, (unsigned)healthy);
      else
        say("sce.%-9s fill 0x%02x: ⚠ no fault with 1 readable byte, but rc 0x%08x differs from the"
            " control's 0x%08x — the call REJECTED rather than read, so this says nothing about a read"
            " extent",
            tag, fill, (unsigned)lo.rc, (unsigned)healthy);
    } else {
      size_t bad = 1, good = kMax; /* bad faults, good does not */
      while (good - bad > 1) {
        const size_t mid = bad + (good - bad) / 2;
        Probe        r   = probe_at_boundary(p, page, mid, fill, call);
        say("sce.%-9s fill 0x%02x N=%zu: %s rc 0x%08x", tag, fill, mid,
            r.faulted ? "FAULTED" : "returned", (unsigned)r.rc);
        if (r.faulted) bad = mid; else good = mid;
      }
      /* The post-control, and it is what makes the number above worth anything: probe the maximum
       * again and require the same answer as before the search. A different rc means the search
       * corrupted the module's state and its result is void, whatever it says. */
      Probe post = probe_at_boundary(p, page, kMax, fill, call);
      if (post.faulted || post.rc != healthy) {
        say("sce.%-9s fill 0x%02x: ⚠ VOID — the post-control at N=%zu answered %s 0x%08x but the"
            " pre-control answered 0x%08x. The search corrupted this module's state (a fault unwound"
            " through it with a lock held), so the floor of %zu is an artefact and NOT a measurement",
            tag, fill, kMax, post.faulted ? "FAULTED" : "rc", (unsigned)post.rc, (unsigned)healthy,
            good);
      } else {
        say("sce.%-9s fill 0x%02x: READ EXTENT FLOOR %zu bytes (faults at %zu, returns at %zu), and the"
            " post-control still answers 0x%08x   <- a floor on this path with these values, not the"
            " structure's size",
            tag, fill, good, bad, good, (unsigned)healthy);
      }
    }
  }
  sigaction(SIGSEGV, &old_segv, nullptr);
  sigaction(SIGBUS, &old_bus, nullptr);
  munmap(p, page * 2);
}

/* Three value sets, because one N is one path. ⚠ Which sets agree is part of the answer and is
 * printed per set rather than reduced to a single number. */
template <class Call>
void read_extent_over_fills(const char* tag, Call&& call) {
  for (unsigned char fill : {(unsigned char)0x00, (unsigned char)0xFF, (unsigned char)0x01})
    read_extent_search(tag, fill, call);
}

}  // namespace

/* Called from main.cpp after the kernel-struct measurements, before the deliberate-fault probes. */
void measure_sce_structs() {
  static unsigned char buf[kBuf];

  /* 0. libSceUserService has to be initialised or every call answers NOT_INITIALIZED (0x80960002)
   *    and writes nothing — measured on the first run. ALREADY_INITIALIZED (0x80960003) is a success
   *    for our purpose: something else in the process got there first. */
  const int32_t us_rc = sceUserServiceInitialize(nullptr);
  say("sce.usinit  sceUserServiceInitialize rc 0x%08x   <- want 0x00000000, or 0x80960003"
      " (ALREADY_INITIALIZED, which is fine); 0x80960002 is NOT_INITIALIZED and means this call"
      " itself failed",
      (unsigned)us_rc);

  /* 1. THE CONTROL, AND IT RUNS FIRST. sceUserServiceGetLoginUserIdList fills a list of user ids,
   *    and the console supports four logins — so a correct measurement says 16 bytes, four int32.
   *    If this line says anything else, every number below it is suspect and none of them should be
   *    believed, let alone asserted. A probe without a control is a number generator. */
  const Extent users = two_fills(
      "users", buf, [](void* b) { return sceUserServiceGetLoginUserIdList(b); },
      "want rc 0/0 and 16 bytes = 4 x int32; anything else and the rest of this section is suspect",
      /*dump=*/true);

  /* 2. Open a pad. The sequence is the one the RetroArch fork runs on hardware: init, the real user
   *    id from the list above (the 0xFF "main user" constant is refused with 0x809b0001), then open,
   *    with "already opened" answered by scePadGetHandle rather than treated as a failure. */
  const int32_t init_rc = scePadInit();
  int32_t       user    = kUserIdInvalid;
  if (users.last >= 4) memcpy(&user, buf, sizeof user);
  int32_t handle = -1;
  if (user != kUserIdInvalid) {
    handle = scePadOpen(user, kPadPortTypeStandard, 0, nullptr);
    if (handle == kPadAlreadyOpened) handle = scePadGetHandle(user, kPadPortTypeStandard, 0);
  }
  say("sce.pad     scePadInit rc 0x%08x, user id %d, handle %d   <- want rc 0, a real user id"
      " (not -1), and a handle > 0",
      (unsigned)init_rc, (int)user, (int)handle);

  /* 3. scePadReadState: the largest of ORB-79.2's eight unmeasured layouts and the one a port is
   *    most likely to get wrong, because it is read every frame and a short buffer corrupts whatever
   *    follows it silently. */
  Extent pad{kBuf, 0, 0, 0, 0, 0};
  if (handle > 0) {
    pad = two_fills(
        "padstate", buf, [handle](void* b) { return scePadReadState(handle, b); },
        "the write extent is this structure's size; compare it with what <orbis/pad.h> claims",
        /*dump=*/true);
  } else {
    say("sce.padstate skipped: no pad handle");
  }

  /* ---------------------------------------------------------------- ABI-8: the other out-parameters
   *
   * Requested by the ps4-abi session. Each is a target from its list of eight unmeasured layouts, and
   * each is read back by the same two-fill method, so one run answers all of them. Order is cheapest
   * and safest first; anything that can end the process is last. */

  two_fills("appinfo", buf, [](void* b) { return sceKernelGetAppInfo(getpid(), b); },
            "sceKernelGetAppInfo: extent is the size of what it fills for this process", true);

  /* 3b. sceKernelGetSystemSwVersion, three tags, because one line cannot answer three questions.
   *     ORB-93, and it exists to replace a claim that was wrong.
   *
   * ⚠ THE CLAIM IT REPLACES. main.cpp's provenance stamp prints how many of 40 bytes are still 0xAA
   *    after this call, and on the first run that was zero, which was reported as "it writes all 40
   *    bytes". It does not follow: the stamp sets the size field itself before calling, so bytes 0..7
   *    read as not-0xAA whether the call touched them or not. Eight of the forty were our own writes,
   *    and the stamp is a single fill besides. The stamp keeps doing its job — attribution — and the
   *    measurement lives here, where it can say what it measured.
   *
   * ⚠ `size` IS AN IN PARAMETER, which is what forces three tags rather than one. "How far does it
   *    write" and "does it write size back" cannot share a line: the first needs those bytes excluded
   *    from the fill, the second needs them looked at. A flag on one record would let a consumer read
   *    a write from 0 that nobody measured. */
  {
    constexpr size_t kDeclared = 0x28;   /* what the predecessor's header claims */
    constexpr size_t kAsked    = 0x40;   /* deliberately larger than the claim */
    auto put_size = [](void* b, uint64_t v) { memcpy(b, &v, sizeof v); };

    /* swver: the extent, with the size field kept out of the fill and NOT renumbered. If the report
     * says [8, L) then nothing measured the start, and that is the honest shape — a consumer that
     * needs a structure size must not get one from here. */
    two_fills(
        "swver", buf,
        [&](void* b) { put_size(b, kDeclared); return sceKernelGetSystemSwVersion(b); },
        "sceKernelGetSystemSwVersion at size 0x28: bytes 0..7 are OURS and excluded, so a report of"
        " [8, L) measures no start and is not a structure size",
        /*dump=*/true, /*from=*/8);
    uint64_t back = 0;
    memcpy(&back, buf, sizeof back);
    /* swversz: does it write the size field back? Asked as its own observation because the answer is
     * one-sided — 0x28 read back means untouched OR written with the same value, and nothing here
     * tells those apart. Only a value that differs from what went in proves a write. */
    say("sce.%-9s size in 0x%llx, size out 0x%llx after the 0x55 run   <- %s", "swversz",
        (unsigned long long)kDeclared, (unsigned long long)back,
        back == kDeclared ? "unchanged: either untouched or written with the same value; this cannot"
                            " tell those apart and records no write"
                          : "DIFFERENT, so the call writes the size field back");

    /* swverbig: asked for more than the header claims. If the extent still ends at 0x28 that is where
     * the call stops; if it grows, 0x28 was only what it was told. ⚠ Either answer is a finding. A
     * refusal is one too, and shows up as rc rather than as a shorter extent. */
    two_fills(
        "swverbig", buf,
        [&](void* b) { put_size(b, kAsked); return sceKernelGetSystemSwVersion(b); },
        "the same call told it has 0x40 bytes: an extent ending at 0x28 means the call stops there,"
        " a larger one means 0x28 was only what it was asked for, and a nonzero rc means it refused",
        /*dump=*/true, /*from=*/8);
  }

  /* ⚠ A KNOWN-MAPPED ADDRESS, NOT AN ARBITRARY ONE: a query about an unmapped page would measure the
   * error path and report a smaller extent than the structure has. The probe's own buffer is mapped by
   * construction, which is the cheapest address we can be sure of. Both flag values, because they may
   * select how much is filled. */
  for (int32_t flags : {0, 1}) {
    char tag[12];
    snprintf(tag, sizeof tag, "vquery%d", flags);
    const void* known = (const void*)buf;
    two_fills(tag, buf,
              [known, flags](void* b) { return sceKernelVirtualQuery(known, flags, b, kBuf); },
              "sceKernelVirtualQuery over a page that is mapped by construction", true);
  }

  {
    const int32_t vo = user != kUserIdInvalid ? sceVideoOutOpen(user, 0, 0, nullptr) : -1;
    say("sce.vout     sceVideoOutOpen rc/handle %d   <- want > 0; a negative value is an error code and"
        " the flip-status probe below is then skipped",
        (int)vo);
    if (vo > 0) {
      two_fills("flipstat", buf, [vo](void* b) { return sceVideoOutGetFlipStatus(vo, b); },
                "sceVideoOutGetFlipStatus with no flip submitted: counters should be zero", true);
      sceVideoOutClose(vo);
    }
  }

  /* ⚠ libSceKeyboard MUST BE LOADED FIRST. sceKeyboardInit on an unloaded module does not fail — it
   * ENDS THE PROCESS with no message and no return, which cost the RetroArch fork two boots. So the
   * load is checked and the whole group is skipped rather than attempted on a maybe. */
  {
    const uint16_t kSysmoduleKeyboard = 0x0106;
    int32_t        loaded             = sceSysmoduleIsLoaded(kSysmoduleKeyboard);
    int32_t        load_rc            = 0;
    if (loaded != 0) {
      load_rc = sceSysmoduleLoadModule(kSysmoduleKeyboard);
      loaded  = sceSysmoduleIsLoaded(kSysmoduleKeyboard);
    }
    say("sce.kbdmod  sceSysmoduleIsLoaded(0x0106) %d, load rc 0x%08x   <- 0 means loaded; anything else"
        " and every keyboard call below is skipped, because sceKeyboardInit on an unloaded module ends"
        " the process silently",
        (int)loaded, (unsigned)load_rc);
    if (loaded == 0) {
      const int32_t kinit = sceKeyboardInit();
      const int32_t kh    = user != kUserIdInvalid ? sceKeyboardOpen(user, 0, 0, nullptr) : -1;
      say("sce.kbd     sceKeyboardInit rc 0x%08x, sceKeyboardOpen rc/handle %d", (unsigned)kinit,
          (int)kh);
      if (kh > 0) {
        two_fills("kbdstate", buf, [kh](void* b) { return sceKeyboardReadState(kh, b); },
                  "sceKeyboardReadState with no key held", true);
        sceKeyboardClose(kh);
      }
    } else {
      say("sce.kbd     SKIPPED: libSceKeyboard is not loaded, and calling into it would end the run");
    }
  }

  /* ------------------------------------------------------------------ ABI-9: the input structures
   *
   * LAST, because every probe in here faults on purpose. Everything above has already printed. */
  say("sce.abi9    --- the page-boundary searches begin here; every probe below faults on purpose and"
      " is caught. Each logs N, whether it faulted, and its rc (ABI-9)");

  if (handle > 0) {
    read_extent_over_fills("lightbar", [handle](void* p) { return scePadSetLightBar(handle, p); });
    read_extent_over_fills("vibrate", [handle](void* p) { return scePadSetVibration(handle, p); });
  } else {
    say("sce.abi9    lightbar and vibrate SKIPPED: no pad handle");
  }

  /* ------------------------------------------------------------------- libSceImeDialog, LAST of all
   *
   * ⚠ MEASURED THE HARD WAY 2026-09-24: the first run of this probe died here with
   * `exception: 0xa0020101 (PRX_NOT_RESOLVED_FUNCTION)` and took every ABI-9 search with it. Linking
   * libSceImeDialog's import stub is NOT enough — until the module is loaded the first call into it
   * ends the process.
   *
   * ⚠ AND IT CANNOT BE GUARDED BY A SIGNAL HANDLER. A missing signal is catchable; an unresolved
   * import is a proxied exception and the process is gone. So sceSysmoduleIsLoaded is the only guard,
   * and everything that needs a module load runs after everything that does not. The same rule is
   * written in runtime/liborbis/src/orbis_arc4random.c for libSceRandom and I failed to apply it here.
   */
  {
    const uint16_t kSysmoduleImeDialog = 0x0096;
    int32_t        loaded              = sceSysmoduleIsLoaded(kSysmoduleImeDialog);
    int32_t        load_rc             = 0;
    if (loaded != 0) {
      load_rc = sceSysmoduleLoadModule(kSysmoduleImeDialog);
      loaded  = sceSysmoduleIsLoaded(kSysmoduleImeDialog);
    }
    say("sce.imemod  sceSysmoduleIsLoaded(0x0096) %d, load rc 0x%08x   <- 0 means loaded. Anything else"
        " and BOTH IME probes are skipped: an unresolved import is not catchable and ends the run"
        " (measured 2026-09-24)",
        (int)loaded, (unsigned)load_rc);
    if (loaded == 0) {
      /* sceImeDialogGetResult with no dialog ever opened. ⚠ Deliberate, and NOT the same measurement
       * as one taken after a dialog: a call that rejects early fills less. */
      two_fills("imeresult", buf, [](void* b) { return sceImeDialogGetResult(b); },
                "sceImeDialogGetResult with NO dialog open: an early rejection fills less than a real"
                " result would, so treat the extent as a floor for this path only",
                true);

      /* ⚠ A LIMIT IN ABI-9's PREMISE FOR THIS TARGET, WORTH READING BEFORE THE NUMBER.
       * sceImeDialogInit almost certainly validates a size or version word first, so with a buffer of
       * 0x00 or 0xFF it rejects before reading the rest. The search then reports where VALIDATION
       * stopped, not where reading would stop for an accepted parameter block. Different facts. */
      read_extent_over_fills("imeinit", [](void* p) { return sceImeDialogInit(p, nullptr); });
      say("sce.abi9    imeinit: ⚠ if every fill gives the same small N, that is where a size or version"
          " check refused, not where reading stops for a parameter block this call accepts");
    } else {
      say("sce.ime     SKIPPED: libSceImeDialog is not loaded, and calling into it would end the run");
    }
  }

  /* 4. The pad fault question, kept because it is the control for the whole method: a call that was
   *    already measured to fault rather than validate. */
  pad_page_boundary_probe(handle, pad.last);

  if (handle > 0) scePadClose(handle);
}

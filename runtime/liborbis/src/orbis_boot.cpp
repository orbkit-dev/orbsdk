// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// See include/orbis_boot.h.
//
// Provenance: it began as OpenGothic's ps4/og_ps4_boot.cpp, moved here on 2026-08-19 with three
// renames a move out of an engine cannot avoid (ps4_log -> orbis_log, ps4_log_fatal ->
// orbis_log_fatal, ps4_idle_forever -> orbis_fatal_action), and moved again out of
// orbis-compat/src/ on 2026-09-20. ⚠ IT IS NO LONGER THAT FILE. The signal handler was rewritten
// by ORB-63 (the mcontext self-calibration, the stack scan) and ORB-64 (si_addr is rip here, and a
// dangling `if` that skipped the fatal action), and the investigation diagnostics were stripped by
// ORB-51. Where a comment below quotes a measurement it says when it was taken; do not read any of
// them as the engine's originals.
//
// It defines one name, orbis::installCrashHandlers, and no
// libc or libc++ name, so the only way into it is a program that calls it: OpenGothic's
// main.cpp, RetroArch's ps4/orbis_crash_handlers.cpp and sonic3air's copy of the same four lines
// all do. It was force-loaded into every other image as well, where nothing called it.
#include <orbis_boot.h>

#include <execinfo.h>
#include <orbis_log.h>
#include <orbis_mmap.h>

#include <orbis/libkernel.h>

#include <cerrno>
#include <csignal>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <stdexcept>
#include <system_error>

namespace {

[[noreturn]] static void ps4TerminateHandler() {
  char msg[512] = "std::terminate with no active exception";
  if(std::exception_ptr p = std::current_exception()) {
    try {
      std::rethrow_exception(p);
      }
    catch(const std::system_error& e) {
      std::snprintf(msg,sizeof(msg),"std::system_error(%s)",e.what());
      }
    catch(const std::runtime_error& e) {
      std::snprintf(msg,sizeof(msg),"std::runtime_error(%s)",e.what());
      }
    catch(const std::logic_error& e) {
      std::snprintf(msg,sizeof(msg),"std::logic_error(%s)",e.what());
      }
    catch(const std::bad_alloc& e) {
      std::snprintf(msg,sizeof(msg),"std::bad_alloc(%s)",e.what());
      }
    catch(const std::exception& e) {
      // GothicNotFoundException lands here: OpenGothic derives it from std::runtime_error
      // via Tempest, and CrashLog's own handler abort()s on it by name without printing.
      std::snprintf(msg,sizeof(msg),"%s","std::exception(");
      std::snprintf(msg+strlen(msg),sizeof(msg)-strlen(msg),"%s)",e.what());
      }
    catch(...) {
      std::snprintf(msg,sizeof(msg),"%s","a non-std exception");
      }
    }
  // The fatal channel, for the reason it exists: this line describes a process that is about to
  // stop existing, and a datagram needs to survive long enough to be sent.
  orbis_log_fatal("fatal: unhandled exception - %s",msg);
  orbis_fatal_action("terminate");
  // Only reached when the host asked for autoexit; a console never gets here.
  _Exit(1);
  }

static const char* signalName(int sig) {
  switch(sig) {
    case SIGSEGV: return "SIGSEGV (bad address)";
    case SIGBUS:  return "SIGBUS (unaligned or unmapped)";
    case SIGFPE:  return "SIGFPE";
    case SIGILL:  return "SIGILL (illegal instruction)";
    case SIGABRT: return "SIGABRT";
    }
  return "?";
  }

// siginfo, not just the number, because the bare signal number separates nothing.
//
// ⚠ BUT si_addr IS rip ON THIS KERNEL, NOT THE FAULTING DATA ADDRESS - measured 2026-09-23, and the
// calibration below says so again where it matters. A triage table used to stand here reading
// "si_addr just below a thread's stack means a stack overflow / at the instruction pointer means an
// illegal instruction / anywhere else means a bad pointer". On this kernel every row collapses into
// the second one, because si_addr always equals rip. Reading it the other way is what cost the
// second console run in ORB-63.
//
// So: rip comes from si_addr or equivalently from mc_rip, and THE FAULTING DATA ADDRESS, IF ANY, IS
// mc_addr - which was 0 in the crash that found this, because nothing recorded one for a #GP. What
// separates a stack overflow from a bad pointer here is mc_addr against the thread's stack bounds,
// and trapno: 9 is T_PROTFLT, a non-canonical or protected address, where 12 is a page fault.
//
// The console's own klog reported this crash as `App Crash reason=0x4` with
// `[gpudump] This is NOT Gpu crash`, and OUR handler printed nothing at all - so the first
// question is whether the handler runs, and the second is what it can say when it does.
// ⚠ WHAT AN ADDRESS BELONGS TO, ASKED OF THE KERNEL INSTEAD OF INFERRED FROM A RANGE.
//
// This exists because of a specific two-day cost. swanstation faulted with rip 0x249303801, and
// establishing only that it was OUTSIDE every loaded module took the kernel's own crash dump -
// which this handler suppresses, because a process that survives its SIGSEGV is never dumped. The
// band it landed in was then argued from carve-out banners printed minutes earlier in the log.
// sceKernelVirtualQuery answers the whole question in one call, at the moment of the fault, and
// distinguishes the two things that band contains and a banner cannot tell apart: the allocator's
// chunks (jemalloc's, through orbis_mmap's carve-outs since ORB-59) and the GPU's buffers, both
// direct memory, both 0x2xxxxxxxx.
//
// ⚠ AND prot IS THE HALF THAT SETTLES ARGUMENTS. Whether rip's page is executable decides between
// "the CPU ran code here" and "the fetch itself faulted", which are different bugs; that had to be
// derived from the page-fault error code and a FreeBSD manual instead of read off the mapping.
//
// ⚠ AND THE THREE FIELDS THIS WANTS ARE CALLED unk01, unk02 AND unk04 IN THE SDK WE BUILD
// AGAINST, WHICH IS WHY THEY ARE PINNED BELOW INSTEAD OF TRUSTED. A later revision of the same
// header - the copy under src/oracles - names the identical struct
//
//     void* start_addr;  void* end_addr;  off_t offset;  int32_t prot;  int32_t mtype;
//
// with the same field order, the same types and the same five bitfields after them, and the one
// field BOTH revisions spell the same way (`offset`) sits in the same slot in each. That is the
// identification, and the static_asserts turn a future reorder into a build failure rather than
// into a fault line that confidently names the wrong pointer - which this handler has already
// printed once, and which cost more than the missing line ever would have.
static_assert(offsetof(OrbisKernelVirtualQueryInfo,offset)==2*sizeof(void*),
            "OrbisKernelVirtualQueryInfo no longer starts with two pointers - re-check which "
            "fields are start_addr/end_addr/prot before printing them under those names");
static_assert(sizeof(OrbisKernelVirtualQueryInfo)>=2*sizeof(void*)+sizeof(off_t)+2*sizeof(int32_t)+32,
            "OrbisKernelVirtualQueryInfo is smaller than the fields this file reads out of it");
static void describeAddress(const char* what, const void* p) {
  OrbisKernelVirtualQueryInfo vq;
  std::memset(&vq,0,sizeof(vq));
  if(sceKernelVirtualQuery(p,0,&vq,sizeof(vq))!=0) {
    // Silence would be wrong HERE and only here: an address the kernel will not describe is not
    // mapped at all, and for rip that is itself the finding.
    orbis_log_fatal("fatal: %s %p is in NO mapping the kernel will describe - not mapped",what,p);
    return;
    }
  // CPU bits only. GPU_READ/GPU_WRITE live in the same word and say nothing about what the CPU
  // was allowed to do at this address, which is the question a fault asks.
  const int32_t prot = vq.unk04;          // prot
  char rwx[4] = { char((prot&0x01)?'r':'-'), char((prot&0x02)?'w':'-'),
                  char((prot&0x04)?'x':'-'), '\0' };
  const char* pool = vq.isDirectMemory   ? "direct"
                   : vq.isFlexibleMemory ? "flexible"
                   : vq.isPooledMemory   ? "pooled"
                   : vq.isStack          ? "stack"
                   :                       "other";
  // name[] comes from the kernel and is not guaranteed terminated.
  char name[sizeof(vq.name)+1];
  std::memcpy(name,vq.name,sizeof(vq.name));
  name[sizeof(vq.name)] = '\0';
  orbis_log_fatal("fatal: %s %p is in %p-%p prot 0x%x (%s) %s%s%s%s",
                what,p,vq.unk01,vq.unk02,(unsigned)prot,rwx,pool,
                vq.isCommitted ? ", committed" : ", NOT committed",
                name[0] ? ", name " : "", name[0] ? name : "");

  // And which carve-out, if it is one of ours. The kernel calls every one of them "direct"; only
  // orbis_mmap.cpp's table knows which are the allocator's heap - and whether the block is still
  // live. (The table is that file's, not this one's; this only asks it.)
  orbis::MmapDirectSpan span;
  if(orbis::mmapDirectDescribe(p,span)) {
    if(span.blockFound)
      orbis_log_fatal("fatal: %s is carve-out %u (base %p) +0x%llx, in a %s block of %llu KiB "
                    "at +0x%llx%s",
                    what,span.index,span.base,(unsigned long long)span.offset,
                    span.blockUsed ? "LIVE" : "FREED",
                    (unsigned long long)(span.blockSize/1024),
                    (unsigned long long)span.blockOff,
                    span.blockUsed ? "" : " - this is a USE AFTER FREE");
    else
      orbis_log_fatal("fatal: %s is carve-out %u (base %p) +0x%llx, in no block of it",
                    what,span.index,span.base,(unsigned long long)span.offset);
    }
  }

// ⚠ THE BYTES AT rip, BECAUSE "OUTSIDE EVERY MODULE" IS WHERE THE swanstation DIAGNOSIS STOPPED.
// An address in anonymous memory has no symbol to look up, so the only way to learn whether it
// holds real generated code or the debris of a freed object is to read it and disassemble it on
// the build machine. Thirty-two bytes is enough for that and small enough to stay one line of
// thought; llvm-mc --disassemble takes the output as it is printed.
//
// ⚠ AND IT IS READ ONLY WHERE THE KERNEL HAS ALREADY SAID IT IS READABLE. A second fault inside
// this handler is fatal and silent - `reentered` is already set by the time it would happen - so
// nothing here dereferences an address on the strength of it having been in a register. The
// window is clamped into the mapping sceKernelVirtualQuery reports, which is also why a rip near
// the start or end of a mapping prints fewer bytes rather than none.
static void dumpCodeAt(const void* p) {
  OrbisKernelVirtualQueryInfo vq;
  std::memset(&vq,0,sizeof(vq));
  if(sceKernelVirtualQuery(p,0,&vq,sizeof(vq))!=0)
    return;
  if(!vq.isCommitted || (vq.unk04&0x01)==0)   // prot
    return;                              // not readable: say nothing rather than fault

  const uint8_t* lo   = static_cast<const uint8_t*>(vq.unk01);   // start_addr
  const uint8_t* hi   = static_cast<const uint8_t*>(vq.unk02);   // end_addr
  const uint8_t* rip  = static_cast<const uint8_t*>(p);
  if(rip<lo || rip>=hi)
    return;
  const uint8_t* from = (rip-lo >= 16) ? rip-16 : lo;
  const uint8_t* to   = (hi-rip  > 16) ? rip+16 : hi;

  for(const uint8_t* row=from; row<to; row+=16) {
    char     line[3*16+1];
    unsigned k = 0;
    for(const uint8_t* b=row; b<to && b<row+16; ++b)
      k += unsigned(std::snprintf(line+k,sizeof(line)-k,"%02x ",unsigned(*b)));
    if(k>0)
      line[k-1] = '\0';
    orbis_log_fatal("fatal: code %p%s: %s",(const void*)row,
                  (rip>=row && rip<row+16) ? " (rip in this row)" : "",line);
    }
  }

static void ps4SignalAction(int sig, siginfo_t* info, void* uctx) {
  (void)uctx;
  // Not async-signal-safe, and deliberately so: a homebrew title that dies quietly is
  // a bug report with no content. Re-raising would give the console the CE-34878-0
  // dialog and nothing else.
  static volatile int reentered = 0;
  if(reentered!=0)
    _Exit(2);
  reentered = 1;
  // orbis_log_fatal and not orbis_log: the ordinary channel is whatever the application chose,
  // and in this port's case it writes UDP only - a datagram from a process the kernel is about to
  // kill may never leave the machine. The fatal one is registered precisely to write synchronously
  // somewhere that survives.
  // ⚠ `info` IS NOT TRUSTED TO BE A POINTER, AND THAT IS NOT PARANOIA - IT WAS A SMALL INTEGER
  // FOR THE WHOLE LIFE OF THIS FILE. The SDK's SA_SIGINFO was Linux's 4 while this kernel is
  // FreeBSD's, which reads 4 as SA_RESETHAND - so the handler was installed one-shot and WITHOUT
  // siginfo, and arrived with FreeBSD's original (int sig, int code, struct sigcontext *scp).
  // `code` was 2. The null check below passed, `info->si_code` faulted inside the SIGSEGV handler
  // with `reentered` already set, and the process _Exit(2)ed in silence. The absence is the proof:
  // "crash handlers installed" appears in log after log and "fatal: signal" in none of them.
  //
  // include/signal.h now corrects the flag values, so this should be a real siginfo_t. The guard
  // stays because a handler that dies is worse than a handler that says less: anything below a
  // page cannot be a valid pointer, and on this platform a page is 16 KiB.
  const bool info_is_pointer = (reinterpret_cast<uintptr_t>(info) >= 0x4000u);
  if(info_is_pointer)
    orbis_log_fatal("fatal: signal %d - %s, si_code %d, si_addr %p (this kernel puts rip here, not the fault)",
                  sig,signalName(sig),info->si_code,info->si_addr);
  else
    orbis_log_fatal("fatal: signal %d - %s, and NO siginfo: the second argument was %p, which is "
                  "too small to be a pointer. The kernel called this handler with FreeBSD's "
                  "original (sig, code, scp) signature, so SA_SIGINFO did not reach it - check the "
                  "SA_* values in the sysroot's sys/signal.h against the kernel's (ORB-34)",
                  sig,signalName(sig),(void*)info);
  // ⚠ THE THIRD ARGUMENT CARRIES THE FAULTING INSTRUCTION AND WAS BEING THROWN AWAY, WHICH COSTS
  // A DIAGNOSIS EVERY TIME THE HANDLER ACTUALLY WORKS. Once this handler catches a signal the
  // process does not die, so the kernel writes NO dump - no registers, no rip, no module list.
  // The very first crash it caught (a null dereference in swanstation) could be described as
  // "si_code 1, address 0" and located no further than that.
  //
  // ⚠ AND THE LAYOUT IS NOT SIMPLY THE HEADER's, EVEN NOW THAT THE HEADER IS FreeBSD's. The
  // mcontext fields are exactly where <sys/ucontext.h> says (verified 2026-09-23; see the note at
  // the end of this function), but the kernel's ucontext prologue is eight words where FreeBSD 11's
  // is two, so a compiled-in offsetof would land six words short of rip. Hence the raw dump as the
  // fallback, and the selector search as the primary: the words are printed and whichever one lands
  // inside a loaded module's text range IS the instruction pointer.
  // ⚠ THE REGISTERS GO OUT BEFORE THE BACKTRACE, BECAUSE A REPORT CAN BE CUT OFF MID-WAY.
  // flycast installs a SIGSEGV handler of its own for its fastmem rewrites; on 2026-09-20 both
  // handlers ran, flycast's ended the process, and this report stopped after the backtrace's first
  // line - so the run that finally reproduced the crash said "fault address 0" and never said where.
  // rip is the one field that turns a crash into a location, so it is printed first now and the
  // backtrace, which is the longer and more skippable half, follows it.
  {
    // Field order of FreeBSD's amd64 mcontext_t, in 8-byte words from the start of the struct.
    enum : int {
      MC_TRAPNO = 16,   // uint32 trapno, then uint16 fs, gs - one word
      MC_ADDR   = 17,
      MC_FLAGS  = 18,   // uint32 flags, then uint16 es, ds
      MC_ERR    = 19,
      MC_RIP    = 20,
      MC_CS     = 21,
      MC_RFLAGS = 22,
      MC_RSP    = 23,
      MC_SS     = 24
    };
    const uint64_t *w = reinterpret_cast<const uint64_t*>(uctx);
    const int words   = 96;               // far past mc_ss for any plausible prefix
    int mc            = -1;

    for(int i = MC_CS; i + (MC_SS - MC_CS) < words; i++)
      if(w[i] == 0x43u && w[i + (MC_SS - MC_CS)] == 0x3bu) { mc = i - MC_CS; break; }

    // ⚠ TWO ANCHORS, BECAUSE THIS KERNEL PUTS rip IN si_addr AND NOT THE FAULTING ADDRESS.
    //
    // The second check used to be mc_addr == si_addr alone, on the reasonable assumption that
    // siginfo carries the address that faulted. It does not here. Measured on hardware 2026-09-23,
    // a SIGBUS in RetroArch: this handler printed "found a context at ctx[8] but mc_addr
    // 0000000000000000 does not match si_addr 0x96113d" - and ctx[8]+MC_RIP is ctx[28], which held
    // 0x96113d exactly. si_addr WAS rip. mc_addr was zero because nothing recorded a data address.
    //
    // So the calibration was right and the guard threw the answer away: the run fell back to
    // sixteen lines of hex and the investigation it was built to end cost a second console run
    // instead. Either anchor agreeing is enough, and the line says which one did, because a reader
    // who knows si_addr is rip reads the dump differently from one who thinks it is the fault.
    const uint64_t si = (uint64_t)(uintptr_t)info->si_addr;
    const bool addr_agrees = (mc >= 0) && info_is_pointer && (w[mc + MC_ADDR] == si);
    const bool rip_agrees  = (mc >= 0) && info_is_pointer && (w[mc + MC_RIP] == si);

    if(mc >= 0 && (addr_agrees || rip_agrees || !info_is_pointer))
    {
      if(rip_agrees && !addr_agrees)
        orbis_log_fatal("fatal: si_addr IS rip on this kernel, not the faulting address - "
                      "mc_addr is %016llx", (unsigned long long)w[mc + MC_ADDR]);
      orbis_log_fatal("fatal: rip %016llx  rsp %016llx  addr %016llx",
                    (unsigned long long)w[mc + MC_RIP],
                    (unsigned long long)w[mc + MC_RSP],
                    (unsigned long long)w[mc + MC_ADDR]);
      orbis_log_fatal("fatal: trapno %u  err %llu  rflags %016llx  (mcontext at ctx[%d])",
                    (unsigned)(w[mc + MC_TRAPNO] & 0xffffffffu),
                    (unsigned long long)w[mc + MC_ERR],
                    (unsigned long long)w[mc + MC_RFLAGS], mc);
      // ⚠ AND THEN WHAT THOSE TWO ADDRESSES ACTUALLY ARE. Everything above this line is a number;
      // these lines are the ones that end an investigation instead of starting one.
      describeAddress("rip", (const void*)(uintptr_t)w[mc + MC_RIP]);
      if(w[mc + MC_ADDR] != 0)
        describeAddress("addr", (const void*)(uintptr_t)w[mc + MC_ADDR]);
      dumpCodeAt((const void*)(uintptr_t)w[mc + MC_RIP]);
      // ⚠ AND THE CALLERS, BY SCANNING THE STACK, BECAUSE backtrace() RETURNS ONE FRAME HERE.
      // Every image in this port is built -fomit-frame-pointer, so the frame-pointer walk above
      // stops at the handler and says nothing about who called the faulting function. Measured
      // 2026-09-23: a SIGBUS in ralloc_free printed exactly one frame, the handler's own, and the
      // caller had to be recovered by reading raw ctx words by eye.
      //
      // A return address is still ON the stack whether or not a frame pointer saved it, so the
      // words above rsp that look like code in this image are the call chain, plus some false
      // positives a reader can discard - a wrong candidate costs one glance, a missing chain costs
      // a console run. Only the eboot's own range is recognised: below 0x800000000 is the program,
      // at and above it are libkernel and the system modules.
      {
        const uint64_t *sp = (const uint64_t*)(uintptr_t)w[mc + MC_RSP];
        char line[256]; size_t at = 0; int found = 0;
        line[0] = 0;
        for(int i = 0; i < 256 && found < 24; i++)
        {
          const uint64_t v = sp[i];
          if(v < 0x400000ull || v >= 0x800000000ull) continue;
          at += (size_t)std::snprintf(line + at, sizeof(line) - at, " %llx", (unsigned long long)v);
          found++;
          if(found % 6 == 0) { orbis_log_fatal("fatal: stack code:%s", line); at = 0; line[0] = 0; }
        }
        if(at) orbis_log_fatal("fatal: stack code:%s", line);
        if(!found) orbis_log_fatal("fatal: no code-looking words in 2 KiB above rsp");
        orbis_log_fatal("fatal: the words above are candidate return addresses from the stack, "
                      "newest first - subtract the module base for a function");
      }
      // ⚠ SUBTRACT THE MODULE BASE FROM rip TO GET A FUNCTION. The kernel writes no dump once
      // this handler survives the signal, so nothing else prints where the module landed -
      // libretro-common/dynamic/dylib.c logs each core's retro_run address at load for exactly
      // this, and its address in the .elf is the other half of the subtraction.
    }
    else
    {
      if(mc < 0)
        orbis_log_fatal("fatal: no mc_cs/mc_ss pair (0x43, 0x3b) in the first %d words of the "
                      "context - the layout is not FreeBSD's amd64 mcontext, raw words follow",
                      words);
      else
        orbis_log_fatal("fatal: found a context at ctx[%d] but mc_addr %016llx does not match "
                      "si_addr %p - not trusting the field names, raw words follow",
                      mc, (unsigned long long)w[mc + MC_ADDR], info_is_pointer ? info->si_addr : nullptr);

      for(int base = 0; base < 64; base += 4)
        orbis_log_fatal("fatal: ctx[%02d..%02d] %016llx %016llx %016llx %016llx",
                      base, base + 3,
                      (unsigned long long)w[base + 0], (unsigned long long)w[base + 1],
                      (unsigned long long)w[base + 2], (unsigned long long)w[base + 3]);
    }
  }

  // ⚠ A BACKTRACE, AND IT IS THE WEAKEST OF THE THREE THINGS ABOVE - KEPT ONLY AS A CROSS-CHECK.
  // It was added when the context dump did not yet contain the instruction pointer: thirty-two raw
  // words of the third argument were printed on hardware and none fell inside the faulting module's
  // .text, so a frame-pointer walk looked like the shorter road to a function name. Both halves of
  // that have since gone: the calibration above finds mc_rip and prints it by name (ORB-63), and
  // every image here is built -fomit-frame-pointer, so this walk returns exactly ONE frame - the
  // handler's own - as measured on a SIGBUS in ralloc_free on 2026-09-23. The stack scan above it
  // is the real caller chain; this stays because it costs nothing and a run where it returns more
  // than one frame would be worth knowing about.
  //
  // ⚠ AND THE MODULE BASE IS NOT IN THIS DUMP, BY DESIGN - the kernel writes no crash dump
  // once this handler survives the signal. libretro-common/dynamic/dylib.c prints each core's
  // retro_run address at load for exactly this purpose; subtract its address in the .elf.
  {
    void *frames[24];
    const int n = backtrace(frames, (int)(sizeof(frames) / sizeof(frames[0])));
    if(n > 0)
      for(int i = 0; i < n; i += 4)
      {
        const int r = (n - i) < 4 ? (n - i) : 4;
        orbis_log_fatal("fatal: frame[%02d..%02d] %016llx %016llx %016llx %016llx",
                      i, i + r - 1,
                      (unsigned long long)(r > 0 ? (uintptr_t)frames[i + 0] : 0),
                      (unsigned long long)(r > 1 ? (uintptr_t)frames[i + 1] : 0),
                      (unsigned long long)(r > 2 ? (uintptr_t)frames[i + 2] : 0),
                      (unsigned long long)(r > 3 ? (uintptr_t)frames[i + 3] : 0));
      }
    else
      orbis_log_fatal("fatal: backtrace returned %d frames", n);
  }

  // ⚠ WHY THE MCONTEXT IS STILL FOUND AT RUN TIME, NOW THAT THE HEADERS ARE FreeBSD's.
  //
  // The original reason was that the SDK shipped musl's ucontext while the kernel passes FreeBSD's,
  // so code here failed to compile on `no member named 'mc_rip' in 'mcontext_t'`. ⚠ THAT REASON IS
  // GONE SINCE ORB-58 and the field offsets are no longer the unknown. Measured 2026-09-23 against
  // the assembled sysroot: <sys/ucontext.h> compiles with mc_rip, and every constant in the enum
  // above is exactly the header's word offset within mcontext_t - mc_trapno 16, mc_addr 17,
  // mc_rip 20, mc_cs 21, mc_rsp 23, mc_ss 24, all six agreeing.
  //
  // What does NOT agree is the PREFIX. FreeBSD 11's ucontext_t puts uc_mcontext at word 2 (after a
  // 16-byte sigset_t); the hardware measurement of 2026-08-30 found mc_ss at ctx[32], which with
  // mc_ss at +24 puts the mcontext at ctx[8] and mc_rip at ctx[28]. So the kernel hands this
  // handler something with an eight-word prologue rather than two, and a compiled-in
  // offsetof(ucontext_t, uc_mcontext.mc_rip) would read six words short of rip. The selector search
  // is what bridges that, and it is the reason to keep it: mc_cs is 0x43 and mc_ss is 0x3b for any
  // user thread and they sit three words apart, so finding the pair fixes the base whatever the
  // prologue turns out to be.
  //
  // ⚠ SO THE ENUM COULD BE static_assert-ed AGAINST THE HEADER AND IS NOT. Doing that would turn a
  // future header change into a build failure instead of a wrong field name in a crash report,
  // which is the right shape - but it is a code change with a console run behind it, so it is a
  // task and not this comment. ORB-64 records it.
  //
  // The calibration and its two anchors are implemented above, where the mcontext is read; this
  // block used to describe them here and had drifted from the code by the time ORB-63 read it.
  //
  // ⚠ AND THE DANGLING `if (uctx != nullptr)` THAT USED TO SIT HERE IS GONE, because it was a
  // defect and not a comment. It had an empty line for a body, so `orbis_fatal_action("signal")`
  // became the body and was skipped for any signal that arrived without a ucontext - while
  // `_Exit(2)` ran regardless. A process dying without its fatal action is exactly the silence this
  // whole file exists to prevent. Both run unconditionally now.
  orbis_fatal_action("signal");
  _Exit(2);
  }


}

void orbis::installCrashHandlers() {
  std::set_terminate(&ps4TerminateHandler);

  // AN ALTERNATE STACK, and without it a stack overflow is UNREPORTABLE: the handler needs
  // stack to run and the overflow is precisely the absence of it, so the fault recurses into
  // the kernel and the process dies with nothing said. That was the leading hypothesis for
  // this crash until klog named it otherwise, and it costs 64 KiB to remove from the list of
  // things a silence can mean. Leaked on purpose - it has to outlive everything.
  //
  //
  // The SDK declares stack_t in Linux's field order and SA_ONSTACK with Linux's value; the
  // kernel wants FreeBSD's. include/signal.h corrects both (ORB-34).
  static stack_t alt = {};
  alt.ss_size  = 64*1024;
  alt.ss_sp    = new char[alt.ss_size];
  alt.ss_flags = 0;
  errno = 0;
  const int altRc  = sigaltstack(&alt,nullptr);
  const int altErr = errno;

  struct sigaction sa = {};
  // `sa.sa_sigaction` DOES NOT COMPILE AS THE SDK DEFINES IT - signal.h:136 names the union member
  // `__sa_sigaction` while :142 defines the macro as `__sa_handler.sa_sigaction`, one underscore
  // pair short. The code that lived here reached through the real member by hand; this repository's
  // own signal.h corrects the macro instead, so the POSIX spelling works and every other consumer
  // of the SDK gets the same repair.
  sa.sa_sigaction = &ps4SignalAction;
  sa.sa_flags     = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&sa.sa_mask);
  const int segvRc = sigaction(SIGSEGV,&sa,nullptr);
  sigaction(SIGBUS, &sa,nullptr);
  sigaction(SIGFPE, &sa,nullptr);
  sigaction(SIGILL, &sa,nullptr);
  sigaction(SIGABRT,&sa,nullptr);

  if(segvRc!=0 || altRc!=0)
    orbis_log("boot: crash handlers: sigaction rc=%d, sigaltstack rc=%d errno=%d",
              segvRc,altRc,altErr);

  // ⚠ AND THIS CALL COVERS THIS THREAD ONLY. FreeBSD keeps the alternate stack in td_sigstk, per
  // THREAD, while sigaction's disposition above is per PROCESS - so what is installed here is the
  // whole crash reporter for every thread in the process, and an alternate stack for exactly one
  // of them.
  //
  // THE OTHER THREADS ARE COVERED IN src/orbis_thread.cpp, and they had to wait for this call to
  // be seen returning 0 on hardware before it was worth spending anything on them. The pthread
  // interposer there now runs every thread it creates through a trampoline that gives itself
  // 64 KiB out of its OWN stack and calls sigaltstack once - so no allocation, nothing to free,
  // and a worker that overflows lands in the handler above rather than in silence. The header
  // orbis_thread.h carries the memory argument.
  //
  // ⚠ THE MAIN THREAD KEEPS THE HEAP BUFFER ABOVE AND IS NOT MOVED ONTO ITS OWN STACK. This
  // function is not the main thread's outermost frame - it returns, and an array declared here
  // would be reclaimed while td_sigstk still pointed at it. The trampoline can do it because it
  // IS the outermost frame of the thread it runs on.
  }

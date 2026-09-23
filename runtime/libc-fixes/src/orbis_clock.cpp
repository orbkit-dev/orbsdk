// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// See include/orbis_clock.h for the defect, the measurement and why no clock id is used.
#ifdef __PS4__

#include <orbis_clock.h>

#include <orbis/libkernel.h>

#include <cerrno>
#include <cstdint>
#include <ctime>
#include <sys/time.h>

// NOT gettimeofday - see realtimeNow() below. This is the kernel call with no libc
// layer above it to come back through.
extern "C" int32_t sceKernelGettimeofday(struct timeval* tv);

namespace {

struct ClockBase {
  uint64_t freq   = 0;   // counter ticks per second, 0 if the SDK would not say
  uint64_t origin = 0;   // counter at first use, so tv_sec stays small and cannot overflow
  };

// Initialised on first use, not from a constructor: libc++ can call this before this
// translation unit's static initialisers have run, and a clock returning garbage during
// startup would be the same class of defect as the one being fixed.
ClockBase& clockBase() {
  static ClockBase b = [] {
    ClockBase t;
    t.freq   = sceKernelGetProcessTimeCounterFrequency();
    t.origin = sceKernelGetProcessTimeCounter();
    return t;
    }();
  return b;
  }

int monotonicNow(struct timespec* ts) {
  ClockBase& b = clockBase();
  if(b.freq==0) {
    // Documented in microseconds, and the clock every other instrument here already trusts.
    const uint64_t us = sceKernelGetProcessTime();
    ts->tv_sec  = static_cast<decltype(ts->tv_sec)> (us/1000000ull);
    ts->tv_nsec = static_cast<decltype(ts->tv_nsec)>((us%1000000ull)*1000ull);
    return 0;
    }
  const uint64_t d = sceKernelGetProcessTimeCounter()-b.origin;
  // Seconds split off first: the remainder is < freq, so the multiply is bounded by
  // freq*1e9, far inside uint64 at any plausible counter frequency.
  ts->tv_sec  = static_cast<decltype(ts->tv_sec)> (d/b.freq);
  ts->tv_nsec = static_cast<decltype(ts->tv_nsec)>((d%b.freq)*1000000000ull/b.freq);
  return 0;
  }

// ⚠ THIS MUST NOT CALL gettimeofday, AND THE FIRST VERSION DID. It cost a console crash on
// the first savegame this port ever attempted. The reasoning that put it there - "gettimeofday
// takes no clock id, so it cannot be misread the way clock_gettime's was" - is true and
// irrelevant: it takes no id because it HARDCODES one and calls the very function this file
// replaces. musl's gettimeofday.lo is, verbatim:
//
//     xor %edi,%edi          ; clockid = 0 = CLOCK_REALTIME
//     mov %r14,%rsi
//     call clock_gettime     ; <- us
//
// The kernel's crash dump named it exactly: `rip` at gettimeofday+0x19, which is that `call`,
// and a backtrace repeating until "the stack frames are too many to display".
//
// It survived five sessions because nothing here asks for the WALL clock - every timer, the
// frame pacing and the audio clock take CLOCK_MONOTONIC. The first consumer of CLOCK_REALTIME
// is a savegame header's timestamp, so the recursion was unreachable until somebody pressed save.
//
//   LEDGER: AN INTERPOSER MUST NOT CALL ANY LIBC FUNCTION THAT MIGHT BE IMPLEMENTED IN TERMS
//   OF THE ONE IT REPLACES. The check is not "does this look like a different function" but
//   "what does the archive member actually call" - one `objdump -d` would have shown it.
int realtimeNow(struct timespec* ts) {
  struct timeval tv = {};
  if(sceKernelGettimeofday(&tv)!=0)
    return -1;
  ts->tv_sec  = static_cast<decltype(ts->tv_sec)> (tv.tv_sec);
  ts->tv_nsec = static_cast<decltype(ts->tv_nsec)>(tv.tv_usec*1000);
  return 0;
  }


} // namespace

// Overrides libkernel.so's export for every reference inside this executable, forced with
// -Wl,-u,clock_gettime (scripts/build-sysroot.sh's OVERRIDE list, decision-20) - the same
// mechanism orbis_paths.cpp uses against `stat` and `open`. (It used to cite orbis_stat.cpp and
// orbis_mmap.cpp: the first no longer exists, its work having moved into orbis_paths.cpp, and the
// second no longer interposes `mmap` at all since ORB-59.) libc++ is
// linked statically here, so its steady_clock and high_resolution_clock resolve to this.
extern "C" int clock_gettime(clockid_t id, struct timespec* ts) {
  if(ts==nullptr) {
    errno = EFAULT;
    return -1;
    }
  // FreeBSD's clock ids, which the sysroot has had since ORB-18. Linux's CLOCK_MONOTONIC_RAW,
  // _COARSE and CLOCK_BOOTTIME, which this switch used to name, do not exist here; the FAST and
  // PRECISE variants below are FreeBSD's own and cover the same intent.
  switch(id) {
    case CLOCK_MONOTONIC:
    case CLOCK_MONOTONIC_PRECISE:
    case CLOCK_MONOTONIC_FAST:
    case CLOCK_UPTIME:
    case CLOCK_UPTIME_PRECISE:
    case CLOCK_UPTIME_FAST:
      return monotonicNow(ts);
    case CLOCK_REALTIME:
    case CLOCK_REALTIME_PRECISE:
    case CLOCK_REALTIME_FAST:
    case CLOCK_SECOND:
      return realtimeNow(ts);
    default:
      // The CPU-time clocks. Nothing here asks for them, and EINVAL would fail a caller for a
      // reason unrelated to what it wanted; a monotonic answer is wrong in the same direction
      // for everyone.
      return monotonicNow(ts);
    }
  }

#endif

// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// sysconf(_SC_NPROCESSORS_*) over the kernel's sysctl, for code that asks how many cores it has.
#include <sys/types.h>   // FreeBSD's sysctl.h needs u_int from here; musl's did not (ORB-58)
#include <sys/sysctl.h>

// ⚠ THE #undef BELOW IS DEAD AND IS KEPT AS A GUARD, NOT AS A FIX. The overlay once shipped a
// unistd.h that #defined sysconf, and without this the forwarding call would have recursed.
// There is no such header and no such macro anywhere in the tree now (ORB-64), so the #undef
// does nothing - it costs a line and would catch the mistake coming back.
#include <unistd.h>
#undef sysconf

extern "C" long sysconf(int);

extern "C" long orbis_sysconf(int name) {
#if defined(__ORBIS__) || defined(__PS4__)
  // Both spellings of the question. _SC_NPROCESSORS_CONF is "configured" and _SC_NPROCESSORS_ONLN
  // is "online"; this console does not offline cores, so they are the same number.
  if (name == _SC_NPROCESSORS_ONLN || name == _SC_NPROCESSORS_CONF) {
    size_t len = sizeof(int);
    int    n   = 0;
    if (sysctlbyname("hw.ncpu", &n, &len, nullptr, 0) == 0 && n > 0)
      return n;
    return 1;
    }
#endif
  return sysconf(name);
  }

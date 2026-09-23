// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The arc4random family over Sony's generator, which is why it exists: sceRandomGetRandomNumber is the
// entropy source on this console. ORB-32.
//
// ⚠ THE OLD REASON WAS WRONG BY THE TIME ANYONE READ IT, AND IT HID A DEFECT. It said this file exists
// because "sysroot/headers/stdlib.h declares it ... musl has no definition". That header went with the
// musl-era corrections, and FreeBSD's libc defines the whole family itself — so the file's purpose is
// the generator underneath, not a missing declaration. Naming a reason that no longer applies made the
// overlap with libc.a look like a leftover rather than the live hazard ORB-76 measured.
//
// ⚠ AND THAT IS WHY arc4random_stir AND arc4random_addrandom ARE HERE. libc.a's gen/arc4random.c.o
// defines all five names in ONE member. Defining three of them here and leaving those two to the C
// library means a program that calls either one pulls that member — which arrives with a second
// definition of the three, and the link dies:
//
//     ld.lld: error: duplicate symbol: arc4random
//     >>> defined at orbis_arc4random.c ... in archive .../liborbis.a
//     >>> defined at arc4random.c ... in archive .../libc.a
//
// Measured 2026-09-23 with a five-line program calling arc4random_stir. Defining all five is what makes
// that member unreachable, and scripts/build-runtimes.sh now checks the whole class over this archive
// rather than over liborbis-compat.a alone.
#include <orbis_log.h>

#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

// The real shape; <orbis/Random.h> declares it with an empty argument list.
int sceRandomGetRandomNumber(void *buf, size_t size);
int sceSysmoduleLoadModule(uint16_t id);
// libSceRandom.sprx. Linking its stub is not enough: until the module is loaded, the first call
// dies with PRX_NOT_RESOLVED_FUNCTION.
#define ORBIS_SYSMODULE_RANDOM 0x00BA

static pthread_once_t g_random_once = PTHREAD_ONCE_INIT;
static int g_random_loaded;

static void random_load(void) {
  g_random_loaded = sceSysmoduleLoadModule(ORBIS_SYSMODULE_RANDOM);
}

// The most sceRandomGetRandomNumber accepts in one call.
#define ORBIS_RANDOM_MAX 64

void arc4random_buf(void *buf, size_t n) {
  unsigned char *p = (unsigned char *)buf;
  pthread_once(&g_random_once, random_load);
  if (g_random_loaded != 0) {
    orbis_log_fatal("arc4random: sceSysmoduleLoadModule(libSceRandom) failed 0x%08x", (unsigned)g_random_loaded);
    abort();
  }
  while (n > 0) {
    const size_t k = n < ORBIS_RANDOM_MAX ? n : ORBIS_RANDOM_MAX;
    const int rc = sceRandomGetRandomNumber(p, k);
    if (rc != 0) {
      // Never hand back predictable bytes.
      orbis_log_fatal("arc4random: sceRandomGetRandomNumber(%zu) failed 0x%08x", k, (unsigned)rc);
      abort();
    }
    p += k;
    n -= k;
  }
}

uint32_t arc4random(void) {
  uint32_t v;
  arc4random_buf(&v, sizeof v);
  return v;
}

// Rejection sampling: values below 2^32 % upper would make the low results more likely.
uint32_t arc4random_uniform(uint32_t upper) {
  if (upper < 2)
    return 0;
  const uint32_t min = (uint32_t)-upper % upper;
  for (;;) {
    const uint32_t r = arc4random();
    if (r >= min)
      return r % upper;
  }
}

// ⚠ THESE TWO EXIST TO KEEP libc.a's MEMBER UNREACHABLE, AND THEY ARE HONESTLY EMPTY. FreeBSD's
// versions reseed its own arc4 state (lib/libc/gen/arc4random.c: _ARC4_LOCK, arc4_stir). There is no
// such state here: every arc4random_buf call asks Sony's generator for fresh bytes, so there is nothing
// to stir and no way to add entropy to a generator we do not own.
//
// That makes doing nothing the correct behaviour rather than a stub. The property arc4random_stir
// exists to repair — a long-lived cached state, shared across a fork — cannot arise when each call
// reaches the kernel. Both are deprecated in FreeBSD 12 and later for the same reason.
void arc4random_stir(void) {}

// The bytes are accepted and dropped. Returning them unused is the truthful outcome; refusing to
// compile would push the problem into every port that calls it for compatibility.
void arc4random_addrandom(unsigned char *dat, int datlen) {
  (void)dat;
  (void)datlen;
}

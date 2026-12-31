// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The arc4random family over the console's generator. All five functions are here because libc.a has them in one
// member: a program that took one of them from there would get the other four twice.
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

// Every call above asks the generator for fresh bytes, so there is no state to stir or to add to.
void arc4random_stir(void) {}

void arc4random_addrandom(unsigned char *dat, int datlen) {
  (void)dat;
  (void)datlen;
}

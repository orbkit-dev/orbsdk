/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * Writable and executable memory for the recompilers of a module: arenas of direct memory with a free list. doc-40.
 */
#include <orbis_jit.h>

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <orbis_system.h>

#include <orbis_env.h>
#include <orbis_report.h>

/* FreeBSD's MAP_FIXED. */
#define ORBIS_JIT_MAP_FIXED 0x0010

#define ORBIS_JIT_PROT_RW  (ORBIS_KERNEL_PROT_CPU_RW)                              /* 0x03 */
#define ORBIS_JIT_PROT_RWX (ORBIS_KERNEL_PROT_CPU_RW | ORBIS_KERNEL_PROT_CPU_EXEC) /* 0x07 */

#define ORBIS_JIT_ARENA_NAME "orbis_jit"

/* A rel32 displacement reaches 2 GiB either way. The module is taken to be up to 256 MiB on each side of the anchor. */
#define ORBIS_JIT_REACH      0x80000000ull
#define ORBIS_JIT_MODULE_SPAN 0x10000000ull
#define ORBIS_JIT_WINDOW     (ORBIS_JIT_REACH - 2ull * ORBIS_JIT_MODULE_SPAN)

/* A block is aligned to a cache line, and the line in front of it has its length. */
#define ORBIS_JIT_ALIGN 64u

#define ORBIS_JIT_MAX_ARENAS 8
#define ORBIS_JIT_MAX_SPANS  256

typedef struct {
   uint8_t *at;
   size_t   len;
} orbis_jit_span;

typedef struct {
   uint8_t       *base;
   size_t         size;
   off_t          phys;
   int            dedicated;   /* from orbis_jit_alloc_at: one block, never divided */
   unsigned       nspans;
   orbis_jit_span span[ORBIS_JIT_MAX_SPANS];
} orbis_jit_arena;

/* Zero before any constructor runs: a constructor can be the first caller. */
static orbis_jit_arena s_arena[ORBIS_JIT_MAX_ARENAS];
static unsigned        s_arenas;

/* -1 not asked, 0 refused, 1 granted and executed. See orbis_jit_state. */
static int s_state = -1;

static const char *orbis_jit_err(int32_t rc)
{
   switch ((uint32_t)rc)
   {
      case 0x80020001u: return "EPERM - not permitted";
      case 0x80020009u: return "EBADF - the flags word was not anonymous";
      case 0x8002000Cu: return "ENOMEM - out of memory or address space";
      case 0x8002000Du: return "EACCES - understood and refused on policy";
      case 0x8002000Eu: return "EFAULT - bad address argument";
      case 0x80020016u: return "EINVAL - malformed request, policy never reached";
      case 0x80020023u: return "EAGAIN - the direct memory pool is exhausted";
      default:          return "not in this file's table";
   }
}

static int s_verbose = -1;

static int orbis_jit_should_log(void)
{
   if (s_verbose < 0)
   {
      const char *const e = orbis_env_get("ORBIS_JIT_VERBOSE");
      s_verbose = (e && *e && *e != '0') ? 1 : 0;
   }
   return s_verbose;
}

/* Not a mutex: a mutex takes kernel memory that this must work without. */
static volatile int s_lock;

static void orbis_jit_lock(void)
{
   while (__atomic_exchange_n(&s_lock, 1, __ATOMIC_ACQUIRE))
      sceKernelUsleep(50);
}

static void orbis_jit_unlock(void)
{
   __atomic_store_n(&s_lock, 0, __ATOMIC_RELEASE);
}

static size_t orbis_jit_round(size_t n, size_t to)
{
   return (n + (to - 1)) & ~(size_t)(to - 1);
}

/* A protection that the kernel grants is not proof, so six bytes of code are written and called: mov eax, 0xc0ffee; ret.
 * Where the memory does not execute, that ends the process, so the log says it first. */
static int s_first_stub = 1;

static int orbis_jit_verify(void *at)
{
   static const uint8_t stub[] = { 0xb8, 0xee, 0xff, 0xc0, 0x00, 0xc3 };
   uint32_t (*fn)(void);
   uint32_t got;

   memcpy(at, stub, sizeof(stub));
   /* Not a cast: an object pointer to a function pointer is not one. */
   memcpy(&fn, &at, sizeof(fn));

   if (s_first_stub || orbis_jit_should_log())
      orbis_report("jit", "calling a stub at %p to prove the promotion. If this is the last jit "
                          "line, the promotion to 0x07 was granted and not honoured, and that is "
                          "the answer rather than a crash to chase.", at);
   s_first_stub = 0;

   got = fn();
   if (got != 0x00c0ffeeu)
   {
      orbis_report("jit", "stub at %p ran and returned 0x%08x, not 0x00c0ffee - not trusting it "
                          "with recompiled code", at, (unsigned)got);
      return 0;
   }
   return 1;
}

static void orbis_jit_record(int ok)
{
   s_state = (s_state < 0) ? ok : (s_state && ok);
}

static uintptr_t orbis_jit_anchor(void)
{
   return (uintptr_t)(void *)&orbis_jit_alloc;
}

static uintptr_t orbis_jit_below(uintptr_t at, uintptr_t distance)
{
   return at > distance ? at - distance : 0;
}

/* Whether every rel32 between the two ranges fits. */
static int orbis_jit_reachable(const void *from, size_t len, const void *to, size_t len2)
{
   const uintptr_t a = (uintptr_t)from;
   const uintptr_t b = (uintptr_t)to;
   const uintptr_t lo = (a < b) ? a : b;
   const uintptr_t hi = ((a + len) > (b + len2)) ? (a + len) : (b + len2);

   return (hi - lo) < ORBIS_JIT_REACH;
}

/* Whether an arena at [base, base+size) is reachable from anywhere in this module. */
static int orbis_jit_near_module(const uint8_t *base, size_t size)
{
   const uintptr_t anchor = orbis_jit_anchor();
   const uintptr_t low    = orbis_jit_below(anchor, ORBIS_JIT_MODULE_SPAN);
   return orbis_jit_reachable((const void *)low, anchor + ORBIS_JIT_MODULE_SPAN - low, base, size);
}

/* Free address space of `len` bytes in [lo, hi), or NULL. MAP_FIXED replaces what is mapped, so the kernel is asked
 * first; a mapping in the way is skipped as a whole. */
static uint8_t *orbis_jit_find_free(uintptr_t lo, uintptr_t hi, size_t len)
{
   const uintptr_t granule = ORBIS_JIT_GRANULE;
   uintptr_t       p       = (lo + granule) & ~(granule - 1);   /* never 0 */
   uintptr_t       run     = p;

   while (p + granule <= hi)
   {
      OrbisKernelVirtualQueryInfo info;
      memset(&info, 0, sizeof(info));

      if (sceKernelVirtualQuery((const void *)p, 0, &info, sizeof(info)) == 0)
      {
         const uintptr_t end = (uintptr_t)info.unk02;
         p   = (end > p) ? ((end + (granule - 1)) & ~(granule - 1)) : (p + granule);
         run = p;
         continue;
      }

      p += granule;
      if (p - run >= len)
         return (uint8_t *)run;
   }
   return NULL;
}

/* Map `len` bytes of direct memory read-write, promote them, and prove they run. `at` is NULL to
 * let the kernel choose or an address to insist on. */
static int orbis_jit_map(orbis_jit_arena *a, void *at, size_t len)
{
   off_t   phys = 0;
   void   *got  = at;
   int32_t rc;

   rc = sceKernelAllocateDirectMemory(0, (off_t)sceKernelGetDirectMemorySize(), len,
                                      ORBIS_JIT_GRANULE, ORBIS_KERNEL_WB_ONION, &phys);
   if (rc != 0)
   {
      orbis_report("jit", "no direct memory for %lu KiB -> 0x%08x (%s)",
                   (unsigned long)(len / 1024), (unsigned)rc, orbis_jit_err(rc));
      return 0;
   }

   /* The kernel refuses execute at map time and grants it afterwards. */
   rc = sceKernelMapNamedDirectMemory(&got, len, ORBIS_JIT_PROT_RW,
                                      at ? ORBIS_JIT_MAP_FIXED : 0,
                                      phys, ORBIS_JIT_GRANULE, ORBIS_JIT_ARENA_NAME);
   if (rc != 0 || !got || (at && got != at))
   {
      orbis_report("jit", "could not map %lu KiB at %p -> 0x%08x (%s), landed at %p",
                   (unsigned long)(len / 1024), at, (unsigned)rc, orbis_jit_err(rc), got);
      if (rc == 0 && got)
         sceKernelMunmap(got, len);
      sceKernelReleaseDirectMemory(phys, len);
      return 0;
   }

   rc = sceKernelMprotect(got, len, ORBIS_JIT_PROT_RWX);
   if (rc != 0)
   {
      orbis_report("jit", "%lu KiB at %p would not take execute -> 0x%08x (%s). The recompiler "
                          "has nowhere to write and must not be used.",
                   (unsigned long)(len / 1024), got, (unsigned)rc, orbis_jit_err(rc));
      sceKernelMunmap(got, len);
      sceKernelReleaseDirectMemory(phys, len);
      orbis_jit_record(0);
      return 0;
   }

   if (!orbis_jit_verify(got))
   {
      sceKernelMunmap(got, len);
      sceKernelReleaseDirectMemory(phys, len);
      orbis_jit_record(0);
      return 0;
   }

   a->base = (uint8_t *)got;
   a->size = len;
   a->phys = phys;
   orbis_jit_record(1);
   return 1;
}

/* How big an arena to take when one is needed. Never smaller than the request that triggered it. */
static size_t orbis_jit_arena_size(size_t atleast)
{
   size_t      mb = 16;
   const char *e  = orbis_env_get("ORBIS_JIT_ARENA_MB");

   if (e && *e)
   {
      const long v = strtol(e, NULL, 10);
      if (v > 0 && v <= 512)
         mb = (size_t)v;
   }

   {
      const size_t want = mb * 1024u * 1024u;
      return orbis_jit_round((atleast > want) ? atleast : want, ORBIS_JIT_GRANULE);
   }
}

/* Take a new arena. `flags` carries ORBIS_JIT_NEAR_TEXT, which chooses the address by search. */
static orbis_jit_arena *orbis_jit_grow(size_t atleast, unsigned flags)
{
   orbis_jit_arena *a;
   size_t           len;

   if (s_arenas >= ORBIS_JIT_MAX_ARENAS)
   {
      orbis_report("jit", "all %d arena slots are in use and %lu KiB more was asked for",
                   ORBIS_JIT_MAX_ARENAS, (unsigned long)(atleast / 1024));
      return NULL;
   }

   a   = &s_arena[s_arenas];
   len = orbis_jit_arena_size(atleast);

   if (flags & ORBIS_JIT_NEAR_TEXT)
   {
      const uintptr_t anchor = orbis_jit_anchor();
      uint8_t        *at;

      at = orbis_jit_find_free(anchor + ORBIS_JIT_MODULE_SPAN, anchor + ORBIS_JIT_WINDOW, len);
      if (!at)
         at = orbis_jit_find_free(orbis_jit_below(anchor, ORBIS_JIT_WINDOW),
                                  orbis_jit_below(anchor, ORBIS_JIT_MODULE_SPAN), len);

      if (!at)
      {
         orbis_report("jit", "no free %lu KiB within rel32 reach of this module (anchor %p). A "
                             "buffer outside it would not run slower, it would jump somewhere "
                             "arbitrary, so this is a refusal rather than a fallback.",
                      (unsigned long)(len / 1024), (void *)anchor);
         return NULL;
      }

      if (!orbis_jit_map(a, at, len))
         return NULL;
   }
   else if (!orbis_jit_map(a, NULL, len))
      return NULL;

   /* Explicit rather than relying on .bss: freeing a dedicated arena compacts the table, so a slot
    * can be reused by a later grow. */
   a->dedicated   = 0;
   a->nspans      = 1;
   a->span[0].at  = a->base;
   a->span[0].len = a->size;
   s_arenas++;

   if (s_arenas == 1 || orbis_jit_should_log())
      orbis_report("jit", "arena %u: %lu KiB at %p%s", s_arenas, (unsigned long)(len / 1024),
                   (void *)a->base,
                   (flags & ORBIS_JIT_NEAR_TEXT) ? ", within rel32 reach of this module" : "");
   return a;
}

static void *orbis_jit_take(orbis_jit_arena *a, size_t len)
{
   unsigned i;

   for (i = 0; i < a->nspans; i++)
   {
      uint8_t *at;

      if (a->span[i].len < len)
         continue;

      at = a->span[i].at;
      if (a->span[i].len == len)
      {
         memmove(&a->span[i], &a->span[i + 1],
                 (size_t)(a->nspans - i - 1) * sizeof(a->span[0]));
         a->nspans--;
      }
      else
      {
         a->span[i].at  += len;
         a->span[i].len -= len;
      }
      return at;
   }
   return NULL;
}

/* Puts a block back into the list, which is in order of address, and joins it with its neighbours. */
static void orbis_jit_give(orbis_jit_arena *a, uint8_t *at, size_t len)
{
   unsigned i = 0;
   int      before, after;

   while (i < a->nspans && a->span[i].at < at)
      i++;
   before = i > 0 && a->span[i - 1].at + a->span[i - 1].len == at;
   after  = i < a->nspans && at + len == a->span[i].at;

   if (before)
   {
      a->span[i - 1].len += len;
      if (after)
      {
         a->span[i - 1].len += a->span[i].len;
         memmove(&a->span[i], &a->span[i + 1], (size_t)(a->nspans - i - 1) * sizeof(a->span[0]));
         a->nspans--;
      }
   }
   else if (after)
   {
      a->span[i].at   = at;
      a->span[i].len += len;
   }
   else if (a->nspans < ORBIS_JIT_MAX_SPANS)
   {
      memmove(&a->span[i + 1], &a->span[i], (size_t)(a->nspans - i) * sizeof(a->span[0]));
      a->span[i].at  = at;
      a->span[i].len = len;
      a->nspans++;
   }
   else
      orbis_report("jit", "the free list is full, so %lu KiB at %p are lost", (unsigned long)(len / 1024), (void *)at);
}

void *orbis_jit_alloc(size_t size, unsigned flags)
{
   const size_t len = orbis_jit_round(size ? size : 1, ORBIS_JIT_ALIGN) + ORBIS_JIT_ALIGN;
   void        *at  = NULL;
   unsigned     i;

   if (size > sceKernelGetDirectMemorySize())
      return NULL;
   orbis_jit_lock();

   for (i = 0; i < s_arenas && !at; i++)
   {
      if (s_arena[i].dedicated)
         continue;
      if ((flags & ORBIS_JIT_NEAR_TEXT) &&
          !orbis_jit_near_module(s_arena[i].base, s_arena[i].size))
         continue;
      at = orbis_jit_take(&s_arena[i], len);
   }

   if (!at)
   {
      orbis_jit_arena *a = orbis_jit_grow(len, flags);
      if (a)
         at = orbis_jit_take(a, len);
   }

   if (at)
   {
      memcpy(at, &len, sizeof(len));
      at = (uint8_t *)at + ORBIS_JIT_ALIGN;
   }

   orbis_jit_unlock();
   return at;
}

void *orbis_jit_alloc_at(void *addr, size_t size)
{
   const size_t len = orbis_jit_round(size ? size : 1, ORBIS_JIT_GRANULE);
   void        *at  = NULL;

   if (size > sceKernelGetDirectMemorySize())
      return NULL;
   if (!addr || ((uintptr_t)addr & (ORBIS_JIT_GRANULE - 1)))
   {
      orbis_report("jit", "%p is not a %u-byte aligned address, which sceKernelMapDirectMemory "
                          "rejects as malformed rather than refusing on policy",
                   addr, ORBIS_JIT_GRANULE);
      return NULL;
   }

   orbis_jit_lock();

   if (s_arenas >= ORBIS_JIT_MAX_ARENAS)
      orbis_report("jit", "all %d arena slots are in use", ORBIS_JIT_MAX_ARENAS);
   else if (!orbis_jit_find_free((uintptr_t)addr, (uintptr_t)addr + len, len))
      orbis_report("jit", "%p is already mapped, and MAP_FIXED here would replace whatever is "
                          "there rather than fail", addr);
   else if (orbis_jit_map(&s_arena[s_arenas], addr, len))
   {
      s_arena[s_arenas].dedicated = 1;
      at = s_arena[s_arenas].base;
      s_arenas++;
   }

   orbis_jit_unlock();
   return at;
}

void orbis_jit_free(void *addr)
{
   unsigned i;

   if (!addr)
      return;

   orbis_jit_lock();

   for (i = 0; i < s_arenas; i++)
   {
      uint8_t *const at = (uint8_t *)addr;

      if (at < s_arena[i].base || at >= s_arena[i].base + s_arena[i].size)
         continue;

      if (s_arena[i].dedicated)
      {
         if (at != s_arena[i].base)
         {
            /* A dedicated arena is one block at one address, so an interior pointer is not a free
             * of it - unmapping on that would take the caller's whole code buffer away. */
            orbis_report("jit", "%p is inside the dedicated arena at %p but is not its base",
                         addr, (void *)s_arena[i].base);
            break;
         }
         sceKernelMunmap(s_arena[i].base, s_arena[i].size);
         sceKernelReleaseDirectMemory(s_arena[i].phys, s_arena[i].size);
         memmove(&s_arena[i], &s_arena[i + 1],
                 (size_t)(s_arenas - i - 1) * sizeof(s_arena[0]));
         s_arenas--;
         memset(&s_arena[s_arenas], 0, sizeof(s_arena[0]));
      }
      else
      {
         uint8_t *const blk = at - ORBIS_JIT_ALIGN;
         size_t         len = 0;

         memcpy(&len, blk, sizeof(len));
         if (len < 2 * ORBIS_JIT_ALIGN || (len & (ORBIS_JIT_ALIGN - 1)) ||
             blk + len > s_arena[i].base + s_arena[i].size)
            orbis_report("jit", "the block header in front of %p reads %lu, which is not a length "
                                "this file wrote - leaking it rather than handing that span out "
                                "again", addr, (unsigned long)len);
         else
            orbis_jit_give(&s_arena[i], blk, len);
      }
      break;
   }

   orbis_jit_unlock();
}

/* The ranges that were made executable. A repeated request must not write the test code over the generated code. */
#define ORBIS_JIT_MAX_PROMOTED 16
static struct { uintptr_t base, end; int ok; } s_promoted[ORBIS_JIT_MAX_PROMOTED];
static unsigned s_promoted_n;

int orbis_jit_protect(void *addr, size_t len)
{
   uintptr_t base = (uintptr_t)addr;
   uintptr_t end  = base + len;
   int       overlap = -1;
   int       ok;
   int32_t   rc;
   unsigned  i;

   base &= ~(uintptr_t)(ORBIS_JIT_GRANULE - 1);
   end   = (end + (ORBIS_JIT_GRANULE - 1)) & ~(uintptr_t)(ORBIS_JIT_GRANULE - 1);

   orbis_jit_lock();

   for (i = 0; i < s_promoted_n; i++)
      if (base >= s_promoted[i].base && end <= s_promoted[i].end)
      {
         ok = s_promoted[i].ok;
         orbis_jit_unlock();
         return ok;
      }

   for (i = 0; i < s_promoted_n; i++)
      if (base < s_promoted[i].end && end > s_promoted[i].base)
      {
         overlap = (int)i;
         break;
      }

   rc = sceKernelMprotect((void *)base, (size_t)(end - base), ORBIS_JIT_PROT_RWX);
   if (rc != 0)
   {
      orbis_report("jit", "%p (%lu KiB) would not take execute - sceKernelMprotect returned "
                          "0x%08x (%s). The recompiler has nowhere to write and must not be used.",
                   (void *)base, (unsigned long)((end - base) / 1024), (unsigned)rc,
                   orbis_jit_err(rc));
      ok = 0;
   }
   else if (overlap >= 0)
   {
      ok = s_promoted[overlap].ok;
      if (base < s_promoted[overlap].base)
         s_promoted[overlap].base = base;
      if (end > s_promoted[overlap].end)
         s_promoted[overlap].end = end;
      orbis_jit_unlock();
      return ok;
   }
   else
   {
      const int say = s_first_stub || orbis_jit_should_log();
      ok = orbis_jit_verify(addr) ? 1 : 0;
      if (say || !ok)
         orbis_report("jit", "%lu KiB at %p is %s", (unsigned long)(len / 1024), addr,
                      ok ? "writable and executable" : "NOT executable");
   }

   orbis_jit_record(ok);

   if (s_promoted_n < ORBIS_JIT_MAX_PROMOTED)
   {
      s_promoted[s_promoted_n].base = base;
      s_promoted[s_promoted_n].end  = end;
      s_promoted[s_promoted_n].ok   = ok;
      s_promoted_n++;
   }
   else
      orbis_report("jit", "no slot to record %p - a repeat request for these pages will re-run the "
                          "stub check and overwrite generated code", (void *)base);

   orbis_jit_unlock();
   return ok;
}

int orbis_jit_state(void)
{
   return s_state;
}

/* The end of a module (runtime/crt/crtlib.c). */
void __orbsdk_jit_release(void);
void __orbsdk_jit_release(void)
{
   orbis_jit_lock();
   while (s_arenas)
   {
      const orbis_jit_arena *const a = &s_arena[--s_arenas];
      sceKernelMunmap(a->base, a->size);
      sceKernelReleaseDirectMemory(a->phys, a->size);
   }
   orbis_jit_unlock();
}

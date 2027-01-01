/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The free list and the address arithmetic of orbis_jit.c, on the host. The kernel is the functions below, and the test
 * code is not run.
 */
#include <assert.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/types.h>

typedef struct { uint64_t start, end; } SceKernelVirtualQueryInfo;
#define ORBSDK_MEMORY_CACHED 0
#define ORBSDK_PROT_CPU_RW 3
#define ORBSDK_PROT_CPU_EXEC 4
#define ORBSDK_ORBIS_SYSTEM_H   /* instead of the console's */

static size_t sceKernelGetDirectMemorySize(void) { return 1u << 30; }
static int sceKernelAllocateDirectMemory(off_t a, off_t b, size_t n, size_t al, int t, off_t *p) { (void)a; (void)b; (void)n; (void)al; (void)t; *p = 0; return 0; }
static int sceKernelMapNamedDirectMemory(void **at, size_t n, int prot, int flags, off_t p, size_t al, const char *name)
{
   (void)prot; (void)flags; (void)p; (void)al; (void)name;
   *at = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
   return *at == MAP_FAILED;
}
static int sceKernelMprotect(void *a, size_t n, int p) { (void)a; (void)n; (void)p; return 0; }
static int sceKernelMunmap(void *a, size_t n) { return munmap(a, n); }
static int sceKernelReleaseDirectMemory(off_t p, size_t n) { (void)p; (void)n; return 0; }
static int sceKernelUsleep(unsigned n) { (void)n; return 0; }
static int sceKernelVirtualQuery(const void *a, int f, SceKernelVirtualQueryInfo *i, size_t n) { (void)a; (void)f; (void)i; (void)n; return -1; }

#include "../src/orbis_jit.c"

const char *orbis_env_get(const char *name) { (void)name; return NULL; }
static int reports;
void orbis_report(const char *tag, const char *fmt, ...) { (void)tag; (void)fmt; reports++; }

int main(void)
{
   enum { N = 600 };
   static void *p[N];
   int i;

   /* A program at 0x400000: the search below it must not wrap, and an arena far above is not within reach. */
   assert(orbis_jit_below(0x400000, ORBIS_JIT_MODULE_SPAN) == 0);
   assert(!orbis_jit_reachable((void *)0, 0x10400000, (void *)0x900000000, 0x1000000));
   assert(orbis_jit_reachable((void *)0, 0x10400000, (void *)0x20000000, 0x1000000));
   assert(orbis_jit_find_free(0, 0x100000, 0x4000) != NULL);

   assert(orbis_jit_alloc((size_t)-1, 0) == NULL);
   assert(orbis_jit_alloc((size_t)-64, 0) == NULL);

   /* The first arena is made by hand, without the code that runs. */
   assert(sceKernelMapNamedDirectMemory((void **)&s_arena[0].base, 1 << 20, 0, 0, 0, 0, "") == 0);
   s_arena[0].size = s_arena[0].span[0].len = 1 << 20;
   s_arena[0].span[0].at = s_arena[0].base;
   s_arena[0].nspans = s_arenas = 1;

   for (i = 0; i < N; i++)
      assert((p[i] = orbis_jit_alloc(100, 0)) != NULL && ((uintptr_t)p[i] & 63) == 0);
   /* Every other block: more free pieces than the list has places. A block next to a free one needs no place. */
   for (i = 0; i < 2 * (ORBIS_JIT_MAX_SPANS - 1); i += 2)
      orbis_jit_free(p[i]);
   assert(s_arena[0].nspans == ORBIS_JIT_MAX_SPANS && reports == 0);
   for (i = 1; i < 2 * (ORBIS_JIT_MAX_SPANS - 1); i += 2)
      orbis_jit_free(p[i]);
   assert(reports == 0);
   for (i = 2 * (ORBIS_JIT_MAX_SPANS - 1); i < N; i++)
      orbis_jit_free(p[i]);
   assert(s_arena[0].nspans == 1 && s_arena[0].span[0].len == 1 << 20 && reports == 0);
   puts("ok      the executable-memory allocator's free list and addresses");
   return 0;
}

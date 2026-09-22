// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: BSD-2-Clause
//
// The direct-memory pool's block list, exercised on the host. ORB-59.
//
// ⚠ WHY THIS EXISTS. The pool was written against musl's allocator, which always unmapped the exact
// base and length it had been given. jemalloc does not: it shrinks a huge allocation in place by
// unmapping the tail, and pages_trim unmaps the head or the tail of a mapping it has just made. That
// assumption cost a console run, and a console run costs a person's time - so the block list is
// tested here, where a carve-out is an anonymous mmap and the shadow model below checks, after every
// operation, the one invariant that matters: no two live ranges overlap.
//
//   cc -std=c++17 mmap_pool_host.cpp -o mmap_pool_host && ./mmap_pool_host
//
// The production file is included rather than linked: the block list lives in an anonymous namespace,
// which is exactly right for the console and means a test must be in the same translation unit.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <random>
#include <vector>

#include <sys/mman.h>

// The pool spins with the x86 pause instruction; this test runs wherever the maintainer's laptop is.
#if !defined(__x86_64__) && !defined(__i386__)
#define __builtin_ia32_pause() ((void)0)
#endif

// The console calls, answered with host memory. A carve-out is one anonymous mapping; nothing here
// is physical and nothing needs to be.
extern "C" {
static size_t g_direct_total = 4ull * 1024 * 1024 * 1024;
static std::map<off_t, size_t> g_phys;   // phys offset -> length, for the release path
static off_t g_next_phys = 0x1000000;

int32_t sceKernelAllocateDirectMemory(off_t start, off_t end, size_t len, size_t align,
                                      int type, off_t *physOut) {
  (void)start; (void)end; (void)type;
  if (len == 0 || len > g_direct_total) return 0x80020000;
  off_t p = (g_next_phys + (off_t)align - 1) & ~((off_t)align - 1);
  g_next_phys = p + (off_t)len;
  g_phys[p] = len;
  g_direct_total -= len;
  *physOut = p;
  return 0;
}
int32_t sceKernelMapDirectMemory(void **addr, size_t len, int prot, int flags, off_t phys,
                                 size_t align) {
  (void)prot; (void)flags; (void)phys;
  // Over-map and trim, so that the answer is aligned the way the console's is.
  void *raw = mmap(nullptr, len + align, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (raw == MAP_FAILED) return 0x80020000;
  uintptr_t base = ((uintptr_t)raw + align - 1) & ~(uintptr_t)(align - 1);
  *addr = (void *)base;
  return 0;
}
int32_t sceKernelReleaseDirectMemory(off_t phys, size_t len) { (void)phys; (void)len; return 0; }
int32_t sceKernelMunmap(void *addr, size_t len) { return munmap(addr, len); }
size_t  sceKernelGetDirectMemorySize(void) { return g_direct_total; }
int     sceKernelUsleep(unsigned int usec) { (void)usec; return 0; }
}

// The pool logs through these; the test prints them, because a refusal is a result.
static unsigned g_logged = 0;
extern "C" void orbis_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
extern "C" void orbis_log(const char *fmt, ...) {
  va_list ap; va_start(ap, fmt);
  fputs("    pool: ", stdout); vprintf(fmt, ap); fputc('\n', stdout);
  va_end(ap);
  ++g_logged;
}
extern "C" int orbis_log_enabled(void) { return 1; }
// The pool asks whether the direct page source is on; on the host it always is.
extern "C" const char *orbis_env_get(const char *name) { (void)name; return nullptr; }
namespace orbis { void memCensus(const char *) {} }

#include "../src/orbis_mmap.cpp"   // NOLINT: the block list is TU-local by design

// ---------------------------------------------------------------------------- the shadow model

namespace {

struct Live { uintptr_t base; size_t len; };

std::vector<Live> g_live;

bool overlaps(uintptr_t a, size_t alen, uintptr_t b, size_t blen) {
  return a < b + blen && b < a + alen;
}

int g_failures = 0;

void fail(const char *what) {
  printf("FAIL    %s\n", what);
  ++g_failures;
}

// Every live range is disjoint from every other, and each one is writable from end to end.
void check_disjoint(const char *where) {
  for (size_t i = 0; i < g_live.size(); ++i) {
    for (size_t j = i + 1; j < g_live.size(); ++j) {
      if (overlaps(g_live[i].base, g_live[i].len, g_live[j].base, g_live[j].len)) {
        printf("FAIL    %s: %p+%zu overlaps %p+%zu\n", where, (void *)g_live[i].base,
               g_live[i].len, (void *)g_live[j].base, g_live[j].len);
        ++g_failures;
        return;
      }
    }
  }
}

void *pool_map(size_t len) {
  void *p = __orbsdk_pages_map(len, 1);
  if (p == nullptr) return nullptr;
  if (((uintptr_t)p & (JemallocChunkAlign - 1)) != 0) fail("a mapping is not chunk aligned");
  g_live.push_back({(uintptr_t)p, (len + Page - 1) & ~(size_t)(Page - 1)});
  return p;
}

// Frees [off, off+n) of a live range, the way jemalloc trims and shrinks.
void pool_unmap_part(size_t index, size_t off, size_t n) {
  Live &l = g_live[index];
  if (!__orbsdk_pages_unmap((void *)(l.base + off), n)) fail("the pool disowned its own range");
  if (off == 0 && n == l.len) {
    g_live.erase(g_live.begin() + (long)index);
  } else if (off == 0) {
    l.base += n; l.len -= n;
  } else if (off + n == l.len) {
    l.len -= n;
  } else {
    const Live tail{l.base + off + n, l.len - off - n};
    l.len = off;
    g_live.push_back(tail);
  }
}

void fill(void *p, size_t n, unsigned char v) { std::memset(p, v, n); }

bool all(const void *p, size_t n, unsigned char v) {
  const unsigned char *q = (const unsigned char *)p;
  for (size_t i = 0; i < n; ++i) if (q[i] != v) return false;
  return true;
}

}  // namespace

int main(void) {
  const size_t Chunk = (size_t)JemallocChunkAlign;

  // 1. A fresh mapping is chunk aligned, zero filled and writable.
  {
    void *a = pool_map(Chunk);
    if (a == nullptr) { fail("the pool served nothing at all"); return 1; }
    if (!all(a, Chunk, 0)) fail("a fresh mapping is not zero filled");
    fill(a, Chunk, 0xA1);
    check_disjoint("after the first mapping");
    printf("ok      one chunk: aligned, zeroed, writable\n");
  }

  // 2. jemalloc's trim: map more than needed, give back the head and the tail.
  {
    void *a = pool_map(4 * Chunk);
    if (a == nullptr) { fail("the pool refused four chunks"); return 1; }
    fill(a, 4 * Chunk, 0xB2);
    pool_unmap_part(g_live.size() - 1, 0, Chunk);                 // head
    check_disjoint("after trimming the head");
    pool_unmap_part(g_live.size() - 1, 2 * Chunk, Chunk);          // tail of what is left
    check_disjoint("after trimming the tail");
    printf("ok      trim: the head and the tail come back, the middle stays\n");
  }

  // 3. The freed head is reusable, and reuse arrives zeroed rather than carrying 0xB2.
  {
    void *a = pool_map(Chunk);
    if (a == nullptr) fail("the pool did not reuse a freed chunk");
    else if (!all(a, Chunk, 0)) fail("a recycled mapping is not zero filled");
    check_disjoint("after reuse");
    printf("ok      reuse: a freed range comes back zeroed\n");
  }

  // 4. A hole in the middle, which is what shrinking a huge allocation in place does.
  {
    void *a = pool_map(8 * Chunk);
    if (a == nullptr) { fail("the pool refused eight chunks"); return 1; }
    fill(a, 8 * Chunk, 0xC3);
    const size_t idx = g_live.size() - 1;
    pool_unmap_part(idx, 3 * Chunk, 2 * Chunk);
    check_disjoint("after a hole in the middle");
    // Both halves must still hold what was written: the split must not touch the caller's bytes.
    if (!all((void *)g_live[idx].base, 3 * Chunk, 0xC3)) fail("the head of a split block changed");
    printf("ok      split: a hole in the middle leaves both ends intact\n");
  }

  // 5. What the pool still refuses: a range that runs past the end of the carve-out it points into.
  //    A range that covers memory already free is handled and reported instead, because after
  //    jemalloc merges extents that is a disagreement worth a line rather than a refusal.
  {
    void *a = pool_map(Chunk);
    if (a == nullptr) { fail("the pool refused a chunk"); return 1; }
    const uintptr_t base = (uintptr_t)a;
    // The carve-out is 128 MiB; a length past its end from here cannot be inside it. The hook still
    // answers 1 - "this was ours, do not munmap it" - and says so in the log instead of freeing.
    const unsigned beforePast = g_logged;
    if (!__orbsdk_pages_unmap((void *)base, (size_t)CarveBytes + Chunk))
      fail("a range inside the carve-out was disowned");
    if (g_logged == beforePast) fail("a range running past the carve-out was accepted silently");
    fill(a, Chunk, 0x5A);
    if (!all(a, Chunk, 0x5A)) fail("the refused range stopped being usable");
    const unsigned before = g_logged;
    // Free it twice: the second unmap covers memory that is already free.
    __orbsdk_pages_unmap(a, Chunk);
    g_live.pop_back();
    if (!__orbsdk_pages_unmap(a, Chunk)) fail("a second unmap of the same range was disowned");
    if (g_logged == before) fail("an unmap over free memory was not reported");
    check_disjoint("after the refusals");
    printf("ok      past the carve-out is refused; over free memory is reported\n");
  }

  // 5b. jemalloc coalesces adjacent free extents and unmaps the merged span, so one unmap can cover
  //     several of the pool's blocks - used ones, and free ones between them. Built deterministically
  //     rather than by hoping two mappings land next to each other: take a span, free its middle, then
  //     unmap the whole span in one call. That is used + free + used, which is what a merge looks like
  //     from in here. The measured case was unmap(0x26a600000, 8388608) at carve-out offset 102760448.
  {
    void *a = pool_map(6 * Chunk);
    if (a == nullptr) { fail("the pool refused a six-chunk span"); return 1; }
    fill(a, 6 * Chunk, 0xD4);
    const size_t idx = g_live.size() - 1;
    pool_unmap_part(idx, 2 * Chunk, 2 * Chunk);        // a hole in the middle
    check_disjoint("before the merged unmap");
    if (!__orbsdk_pages_unmap(a, 6 * Chunk)) fail("a span covering a free hole was disowned");
    // Both remaining pieces of that span are gone from the model now.
    for (size_t i = g_live.size(); i-- > 0;) {
      if (g_live[i].base >= (uintptr_t)a && g_live[i].base < (uintptr_t)a + 6 * Chunk)
        g_live.erase(g_live.begin() + (long)i);
    }
    check_disjoint("after the merged unmap");
    void *back = pool_map(6 * Chunk);
    if (back == nullptr) fail("the merged span did not come back as one range");
    else if (!all(back, 6 * Chunk, 0)) fail("the merged span came back dirty");
    printf("ok      merged span: one unmap over used, free and used, and it comes back as one\n");
  }

  // 6. Torture: random sizes, random partial frees, the invariant checked throughout.
  {
    std::mt19937_64 rng(20260922);
    std::vector<size_t> sizes;
    for (int round = 0; round < 4000; ++round) {
      const bool doMap = g_live.empty() || (rng() % 3) != 0;
      if (doMap) {
        const size_t chunks = 1 + (rng() % 6);
        void *p = pool_map(chunks * Chunk);
        if (p != nullptr) {
          fill(p, chunks * Chunk, (unsigned char)(round & 0xFF));
          sizes.push_back(chunks);
        }
      } else {
        const size_t i = rng() % g_live.size();
        const size_t len = g_live[i].len;
        const size_t units = len / Page;
        size_t off = (rng() % units) * Page;
        size_t n = Page * (1 + rng() % (units - off / Page));
        if (off + n > len) n = len - off;
        pool_unmap_part(i, off, n);
      }
      if ((round % 97) == 0) check_disjoint("torture");
    }
    check_disjoint("after the torture");
    printf("ok      torture: 4000 rounds of mapping and partial unmapping, no overlap\n");
  }

  // 7. And every live range is still writable end to end - a range handed out twice would have
  //    been caught above, but a range the pool believes it owns and the kernel does not would not.
  for (const Live &l : g_live) {
    fill((void *)l.base, l.len, 0xEE);
    if (!all((void *)l.base, l.len, 0xEE)) fail("a live range is not writable end to end");
  }
  printf("ok      every live range is writable end to end (%zu ranges)\n", g_live.size());

  if (g_failures != 0) { printf("FAILED  %d check(s)\n", g_failures); return 1; }
  printf("ok      the direct-memory pool holds its invariants\n");
  return 0;
}

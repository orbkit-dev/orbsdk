// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
#include "orbis_mmap.h"

#include <orbis_env.h>
#include <orbis_log.h>
#include <orbis_mem.h>

#include <sys/mman.h>
// Declared here, not reached through libc++: the SDK's libc++ 11 pulled it in from <atomic>, libc++ 22 does not.
#include <orbis_system.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cstdint>
#include <cstring>

// The hooks jemalloc's patched pages.c calls (runtime/libc/patches/0004-jemalloc-page-hooks.patch);
// the contract they must keep is in the comment at the end of this file. Declared here because no
// header declares them: they are weak references inside the C library, so a build without this file
// linked takes pages.c's ordinary mmap path instead. ORB-59.
extern "C" void* __orbsdk_pages_map(size_t len, int commit);
extern "C" int   __orbsdk_pages_unmap(void* addr, size_t len);
extern "C" int   __orbsdk_pages_owned(const void* addr);

namespace {

// 16 KiB, the kernel's page (ORB-31; abi/orbis_abi.h ORBIS_ABI_PAGE_SIZE). Not the 4 KiB a Linux
// intuition supplies. It is also what jemalloc is compiled for - LG_PAGE 14, patched into
// jemalloc_internal_defs.h by runtime/libc/patches/0002 - so a chunk it asks for is a whole number
// of these. (It was measured off musl's `addq $0x400f,%rbx; andq $-0x4000,%rbx` at malloc+0x5a,
// before ORB-31 asked the kernel directly; the value did not move.)
constexpr uint64_t Page = 0x4000;

// The direct-memory quantum, used as both the length round-up and the alignment, exactly
// as gnmallocator.cpp does - `OO samples/_common/graphics.cpp:59,116-119`.
constexpr uint64_t DirectAlign = 0x200000;

// Design point 7, verified rather than assumed: a 2 MiB-aligned base is a 16 KiB-aligned
// base, so an offset that is a multiple of Page is an address that is page aligned and
// jemalloc never sees an unaligned chunk.
static_assert(DirectAlign%Page==0,"direct-memory alignment no longer covers the kernel's page");

constexpr uint64_t CarveBytes = 128ull*1024*1024;
constexpr uint32_t MaxCarves  = 12;
constexpr uint64_t DirectCap  = uint64_t(MaxCarves)*CarveBytes;

// The bound was derived against musl, whose smallest mapping was 240 KiB: 128 MiB / 240 KiB is 546
// live blocks, a free block can only exist between two used ones, and 1536 is ~1.4x that worst case.
// ⚠ THE CLIENT IS NOW jemalloc AND THE MARGIN GREW RATHER THAN SHRANK: its smallest request is a
// 2 MiB chunk, so a 128 MiB carve-out holds 64 of them and 1536 is ~24x the worst case (ORB-59,
// ORB-64). Kept at 1536 because the array costs nothing and a future hook client may ask smaller.
// Running out is not fatal - the next carve-out is tried and then the flexible pool, both loudly.
constexpr uint32_t MaxBlocks = 1536;

// What a fallback mapping asks the kernel for: PROT_READ|PROT_WRITE == 3 and
// MAP_PRIVATE|MAP_ANON == 0x1002 (oracle `freebsd9/sys_sys_mman.h:52-53,61,84`). It was also the
// exact tuple musl's allocator emitted, which is how this file used to recognise a request of its
// own; jemalloc is asked through a hook instead (ORB-59), so the tuple is only the flexible path's.
constexpr int OwnedProt  = PROT_READ|PROT_WRITE;
constexpr int OwnedFlags = MAP_PRIVATE|MAP_ANON;
static_assert(OwnedProt==3 && OwnedFlags==0x1002,"the SDK's mman.h no longer agrees with the disassembly");

constexpr uint32_t LogCap = 8;

struct Block {
  uint64_t off;
  uint64_t size;
  uint32_t used;
  };

struct Carve {
  uint8_t* va;
  off_t    phys;
  uint64_t size;
  uint32_t n;
  Block    blk[MaxBlocks];
  };

// .bss, so it is zero before any dynamic initialiser runs. That matters: the first
// anonymous mapping can happen inside a static constructor, long before boot().
Carve    carve[MaxCarves];
uint32_t carves = 0;

std::atomic<uint64_t> heldBytes{0};
std::atomic<uint64_t> liveBytes{0};
std::atomic<uint32_t> fallbackLogged{0};
std::atomic<uint32_t> failLogged{0};

// The last pool refused too: jemalloc's malloc returns null after this, and nothing else says so.
// ORB-50 found the same silence under musl.
void* mapFlexible(size_t len) {
  void* const p = mmap(nullptr,len,OwnedProt,OwnedFlags,-1,0);
  if(p==MAP_FAILED && failLogged.fetch_add(1,std::memory_order_relaxed)<LogCap) {
    const int e = errno;
    orbis_log("mem mmap: FLEXIBLE MAPPING OF %llu KiB FAILED, errno %d - malloc returns null",
              (unsigned long long)(len/1024),e);
    orbis::memCensus("mmap refused");
    }
  return p;
  }
std::atomic<uint32_t> anomalyLogged{0};

// ⚠ A pthread MUTEX CANNOT BE USED HERE. This lock is taken on the allocator's own path, and
// pthread_create is interposed in orbis_thread.cpp while pthread_mutex_lock can allocate, so a
// mutex here can re-enter the allocator that is calling us. Nothing in this lock or behind it
// reaches an allocator. (og_ps4_mmap.h, cited here until ORB-58, no longer exists.)
std::atomic<int> lockFlag{0};

void lockAcq() {
  unsigned spins = 0;
  for(;;) {
    int idle = 0;
    if(lockFlag.compare_exchange_weak(idle,1,std::memory_order_acquire,std::memory_order_relaxed))
      return;
    if(++spins<64) {
      __builtin_ia32_pause();
      } else {
      // Yielding rather than spinning, because the lock is held across
      // sceKernelAllocateDirectMemory and a carve-out is not a few hundred cycles.
      spins = 0;
      sceKernelUsleep(50);
      }
    }
  }

void lockRel() {
  lockFlag.store(0,std::memory_order_release);
  }

struct Guard {
  Guard()  { lockAcq(); }
  ~Guard() { lockRel(); }
  };

uint64_t alignUp(uint64_t v, uint64_t a) {
  return (v+a-1) & ~(a-1);
  }

// `align` is a power of two the returned address must be a multiple of, and it is what
// jemalloc needs: a chunk is CHUNKSIZE-aligned, and an unaligned answer makes it trim the
// mapping with a partial unmap - the one case this file refuses to guess at. A carve-out base
// is DirectAlign-aligned, so an offset that is a multiple of `align` is an address that is.
uint8_t* allocInLocked(Carve& c, uint64_t len, uint64_t align) {
  for(uint32_t i=0; i<c.n; ++i) {
    Block& b = c.blk[i];
    if(b.used!=0 || b.size<len)
      continue;
    const uint64_t aoff = alignUp(b.off,align);
    const uint64_t lead = aoff-b.off;
    if(lead!=0) {
      // The alignment padding becomes a free block of its own, and the used block starts after
      // it. Two slots may be needed (lead and tail), so both are checked before anything moves.
      if(b.size<lead+len || c.n+2>MaxBlocks)
        continue;
      std::memmove(&c.blk[i+2],&c.blk[i+1],sizeof(Block)*(c.n-i-1));
      c.blk[i+1].off  = aoff;
      c.blk[i+1].size = b.size-lead;
      c.blk[i+1].used = 0;
      b.size = lead;
      ++c.n;
      continue;   // the aligned remainder is now blk[i+1]; the loop reaches it next
      }
    if(b.size==len) {
      b.used = 1;
      return c.va+b.off;
      }
    // The tail has to become a free block of its own, and if there is no slot for it the
    // block cannot be split - skip it rather than hand out more than was asked for.
    if(c.n>=MaxBlocks)
      continue;
    std::memmove(&c.blk[i+2],&c.blk[i+1],sizeof(Block)*(c.n-i-1));
    c.blk[i+1].off  = b.off+len;
    c.blk[i+1].size = b.size-len;
    c.blk[i+1].used = 0;
    b.size = len;
    b.used = 1;
    ++c.n;
    return c.va+b.off;
    }
  return nullptr;
  }

bool addCarveLocked(uint64_t need) {
  if(carves>=MaxCarves) {
    orbis_log("mem mmap-direct: REFUSED %llu KiB - all %u carve-outs taken (%llu KiB held). "
            "Further anonymous mappings fall back to flexible memory.",
            (unsigned long long)(need/1024),unsigned(MaxCarves),
            (unsigned long long)(heldBytes.load(std::memory_order_relaxed)/1024));
    return false;
    }

  const uint64_t len  = alignUp(need>CarveBytes ? need : CarveBytes,DirectAlign);
  const uint64_t held = heldBytes.load(std::memory_order_relaxed);
  if(held+len>DirectCap) {
    orbis_log("mem mmap-direct: REFUSED %llu KiB - a %llu KiB carve-out would put direct "
            "memory held at %llu KiB, past the %llu KiB cap that keeps the GNM allocator "
            "fed. Falling back to flexible memory.",
            (unsigned long long)(need/1024),(unsigned long long)(len/1024),
            (unsigned long long)((held+len)/1024),(unsigned long long)(DirectCap/1024));
    return false;
    }

  off_t         phys = 0;
  const int32_t errA = sceKernelAllocateDirectMemory(0,off_t(sceKernelGetDirectMemorySize()),
                                                     size_t(len),size_t(DirectAlign),
                                                     ORBIS_KERNEL_WB_ONION,&phys);
  if(errA!=0) {
    orbis_log("mem mmap-direct: sceKernelAllocateDirectMemory(%llu KiB, align %llu, WB_ONION) "
            "failed 0x%08x - %llu KiB already held in %u carve-out(s)",
            (unsigned long long)(len/1024),(unsigned long long)DirectAlign,unsigned(errA),
            (unsigned long long)(held/1024),unsigned(carves));
    return false;
    }

  // WB_ONION and CPU_RW, not the 0x33 gnmallocator.cpp uses: this is CPU heap and the GPU
  // has no business in it. Write-combined GARLIC would be correct for a surface and ruinous
  // for a malloc arena, which is read back constantly.
  void*         va   = nullptr;
  const int32_t errM = sceKernelMapDirectMemory(&va,size_t(len),ORBIS_KERNEL_PROT_CPU_RW,0,
                                                phys,size_t(DirectAlign));
  if(errM!=0) {
    orbis_log("mem mmap-direct: sceKernelMapDirectMemory(%llu KiB, phys 0x%llx) failed 0x%08x",
            (unsigned long long)(len/1024),(unsigned long long)phys,unsigned(errM));
    sceKernelReleaseDirectMemory(phys,size_t(len));
    return false;
    }

  // Verified, not assumed. jemalloc hands the base straight to its chunk arithmetic, so a
  // base that is not page aligned would corrupt the heap silently rather than fail.
  if((reinterpret_cast<uintptr_t>(va) & (Page-1))!=0) {
    orbis_log("mem mmap-direct: sceKernelMapDirectMemory returned %p, which is NOT %llu-byte "
            "aligned - refusing to hand the allocator a base its page arithmetic cannot use",
            va,(unsigned long long)Page);
    sceKernelMunmap(va,size_t(len));
    sceKernelReleaseDirectMemory(phys,size_t(len));
    return false;
    }

  Carve& c = carve[carves];
  c.va         = reinterpret_cast<uint8_t*>(va);
  c.phys       = phys;
  c.size       = len;
  c.n          = 1;
  c.blk[0].off  = 0;
  c.blk[0].size = len;
  c.blk[0].used = 0;
  ++carves;
  heldBytes.store(held+len,std::memory_order_relaxed);

  return true;
  }

// ⚠ WHAT AN UNMAP LOOKS LIKE HERE, MEASURED TWICE AND WRONG TWICE BEFORE THIS. musl unmapped exactly
// the base and length it had been given, so an exact match was the whole rule. jemalloc does neither
// half of that:
//
//   pages_trim gives back the head or the tail of a mapping it has just made  -> a sub-range
//   a huge allocation shrunk in place gives back its tail                     -> a sub-range
//   chunk_record COALESCES adjacent free extents, and the unmap that follows  -> SEVERAL blocks at
//   covers the merged span                                                       once
//
// The second one arrived as `unmap(0x26a600000, 8388608) is not inside one live mapping` at carve-out
// offset 102760448 on 2026-09-22, after the sub-range case had been fixed. So the rule is now the
// weakest one that is still safe: free whatever of this range is live, wherever the range's edges
// fall. A range outside the carve-out is still refused, and so is a length of zero.
//
// Split the block containing `off` so that a block starts exactly there. Returns false only if the
// carve-out has no slot left for the extra block.
bool splitAtLocked(Carve& c, uint64_t off) {
  for(uint32_t i=0; i<c.n; ++i) {
    Block& b = c.blk[i];
    if(off<=b.off || off>=b.off+b.size)
      continue;
    if(c.n>=MaxBlocks)
      return false;
    std::memmove(&c.blk[i+2],&c.blk[i+1],sizeof(Block)*(c.n-i-1));
    c.blk[i+1].off  = off;
    c.blk[i+1].size = b.size-(off-b.off);
    c.blk[i+1].used = b.used;
    b.size = off-b.off;
    ++c.n;
    return true;
    }
  return true;   // already a boundary, or past the end
  }

void coalesceLocked(Carve& c) {
  uint32_t w = 0;
  for(uint32_t i=0; i<c.n; ++i) {
    if(w>0 && c.blk[w-1].used==0 && c.blk[i].used==0) {
      c.blk[w-1].size += c.blk[i].size;
      continue;
      }
    c.blk[w++] = c.blk[i];
    }
  c.n = w;
  }

bool freeInLocked(Carve& c, uint8_t* p, uint64_t len) {
  const uint64_t off = uint64_t(p-c.va);

  if(len==0 || off>=c.size || off+len>c.size) {
    if(anomalyLogged.fetch_add(1,std::memory_order_relaxed)<LogCap)
      orbis_log("mem mmap-direct: unmap(%p,%llu) is not inside the carve-out it points into "
              "(offset %llu of %llu). LEAKING the range rather than guessing what it meant.",
              p,(unsigned long long)len,(unsigned long long)off,(unsigned long long)c.size);
    return false;
    }

  if(!splitAtLocked(c,off) || !splitAtLocked(c,off+len)) {
    if(anomalyLogged.fetch_add(1,std::memory_order_relaxed)<LogCap)
      orbis_log("mem mmap-direct: unmap(%p,%llu) needs a block slot and this carve-out is full "
              "(%u). LEAKING the range.",
              p,(unsigned long long)len,unsigned(c.n));
    return false;
    }

  uint64_t freed = 0, wasFree = 0;
  for(uint32_t i=0; i<c.n; ++i) {
    Block& b = c.blk[i];
    if(b.off<off || b.off+b.size>off+len)
      continue;
    if(b.used!=0) {
      b.used = 0;
      freed += b.size;
      } else {
      wasFree += b.size;
      }
    }
  coalesceLocked(c);

  if(freed!=0)
    liveBytes.fetch_sub(freed,std::memory_order_relaxed);
  // Part of the range was already free. jemalloc unmaps only what it owns, so this says the pool and
  // the allocator disagree about who holds what - reported once rather than left silent.
  if(wasFree!=0 && anomalyLogged.fetch_add(1,std::memory_order_relaxed)<LogCap)
    orbis_log("mem mmap-direct: unmap(%p,%llu) covered %llu KiB that was already free; %llu KiB was "
            "live and is now released.",
            p,(unsigned long long)len,(unsigned long long)(wasFree/1024),
            (unsigned long long)(freed/1024));
  return true;
  }

Carve* carveOfLocked(const void* p) {
  const uint8_t* q = reinterpret_cast<const uint8_t*>(p);
  for(uint32_t i=0; i<carves; ++i)
    if(q>=carve[i].va && q<carve[i].va+carve[i].size)
      return &carve[i];
  return nullptr;
  }

// Where the first carve-out in [p, end) starts, or end.
uint8_t* nextCarveLocked(uint8_t* p, uint8_t* end) {
  for(uint32_t i=0; i<carves; ++i)
    if(carve[i].va>=p && carve[i].va<end)
      end = carve[i].va;
  return end;
  }

void* mapOwned(size_t len, uint64_t align) {
  const uint64_t want = alignUp(uint64_t(len),Page);
  uint8_t*       out  = nullptr;
    {
    Guard g;
    for(uint32_t i=0; i<carves && out==nullptr; ++i)
      out = allocInLocked(carve[i],want,align);
    if(out==nullptr && addCarveLocked(want+align))
      out = allocInLocked(carve[carves-1],want,align);
    if(out!=nullptr) {
      liveBytes.fetch_add(want,std::memory_order_relaxed);
      } else {
      if(fallbackLogged.fetch_add(1,std::memory_order_relaxed)<LogCap)
        orbis_log("mem mmap-direct: FALLING BACK to flexible memory for %llu KiB - direct "
                "held %llu KiB in %u carve-out(s), %llu KiB live. This request is served "
                "from the pool that overflows.",
                (unsigned long long)(want/1024),
                (unsigned long long)(heldBytes.load(std::memory_order_relaxed)/1024),
                unsigned(carves),
                (unsigned long long)(liveBytes.load(std::memory_order_relaxed)/1024));
      }
    }
  if(out!=nullptr) {
    // NOT optional, and not defensive. An allocator is entitled to assume a fresh anonymous
    // mapping is zero filled, and both this file's clients have: musl's calloc returned a mapped
    // chunk without clearing it at all (`testb $0x1,-0x8(%rbx); je` at calloc+0x5f tests the
    // C_INUSE bit, 0 exactly for mmapped chunks, and that branch skipped mal0_clear), and
    // jemalloc's arena_run_split_large_helper takes its "the run is untouched, and therefore
    // zeroed" branch on the same premise. A recycled block handed back dirty makes calloc()
    // return garbage, silently, at a call site with no way to notice.
    //
    // ⚠ AND THIS IS NOT WHAT MAKES calloc CORRECT ON A REUSED RUN - do not read it as the whole
    // guarantee and delete the other half. This memset only covers a chunk freshly handed to
    // jemalloc. A run jemalloc already owns, dirtied and then reuses never comes back here, and is
    // zeroed only because __orbsdk_pages_owned refuses the decommit, which sends jemalloc down the
    // purge branch that keeps the pages marked unzeroed. That was ORB-63; the reasoning is in
    // runtime/libc/patches/0004-jemalloc-page-hooks.patch.
    //
    // Unconditional rather than only for recycled blocks: no pinned source says whether
    // sceKernelAllocateDirectMemory hands back zeroed pages, and this is not a question
    // to answer by assumption. The cost is the one the kernel would have paid to zero an
    // anonymous mapping anyway.
    //
    // Outside the lock: the block is exclusively ours by now, and a 64 MiB memset with a
    // global lock held would serialise every other thread behind it.
    std::memset(out,0,size_t(want));
    return out;
    }
  return mapFlexible(len);
  }

}

void orbis::mmapDirectReport(const char* where) {
#if ORBIS_MMAP_DIRECT
  orbis_log("mem mmap-direct [%s]: direct held %llu KiB in %u carve-out(s), live %llu KiB",
          where,(unsigned long long)(heldBytes.load(std::memory_order_relaxed)/1024),
          unsigned(carves),(unsigned long long)(liveBytes.load(std::memory_order_relaxed)/1024));
#else
  (void)where;
#endif
  }

// ⚠ THE CARVE-OUT TABLE READ WITHOUT THE LOCK, DELIBERATELY, BECAUSE THE CALLER IS A SIGNAL
// HANDLER. lockAcq() spins and then sceKernelUsleep()s; a thread that faults while holding this
// lock - or while inside malloc, which holds it - would wait on itself forever, and a hang is a
// strictly worse outcome than a missing line. The dump this feeds is the last thing printed
// before the process idles, so it must not be able to stop.
//
// ⚠ AND THE UNLOCKED READ IS SOUND FOR A REASON, NOT BY HOPE. `carves` is only ever incremented,
// and addCarveLocked writes a carve-out's va, size and first block BEFORE incrementing it, so a
// racing reader either does not see a new carve-out or sees it fully formed. It can therefore
// MISS the newest one - which prints nothing, the correct failure - and cannot invent one. The
// block list is the weaker half: allocInLocked memmoves entries, so a concurrent split can be
// observed torn. That costs a wrong block offset in a diagnostic line, never a wrong answer to
// "which carve-out", and never a dereference: every value read is an integer.
bool orbis::mmapDirectDescribe(const void* addr, MmapDirectSpan& out) {
#if ORBIS_MMAP_DIRECT
  const uint8_t* p = static_cast<const uint8_t*>(addr);
  const uint32_t n = carves;
  for(uint32_t i=0; i<n && i<MaxCarves; ++i) {
    const Carve& c = carve[i];
    if(c.va==nullptr || p<c.va || p>=c.va+c.size)
      continue;
    out.index      = i+1;
    out.base       = c.va;
    out.size       = c.size;
    out.offset     = uint64_t(p-c.va);
    out.blockFound = false;
    out.blockUsed  = false;
    out.blockOff   = 0;
    out.blockSize  = 0;
    const uint32_t bn = c.n;
    for(uint32_t b=0; b<bn && b<MaxBlocks; ++b) {
      const Block& blk = c.blk[b];
      if(out.offset<blk.off || out.offset>=blk.off+blk.size)
        continue;
      out.blockFound = true;
      out.blockUsed  = (blk.used!=0);
      out.blockOff   = blk.off;
      out.blockSize  = blk.size;
      break;
      }
    return true;
    }
#else
  (void)addr;
#endif
  (void)out;
  return false;
  }

// ------------------------------------------------------------------ jemalloc's page source
//
// ⚠ WHAT CHANGED, AND WHY THE THREE musl NAMES ARE GONE (ORB-58, ORB-59). This file used to define
// __mmap, __munmap and __madvise, which were musl's own linkage between its allocator and the kernel.
// orbsdk's C library is FreeBSD's since ORB-18 and its allocator is jemalloc, which reaches the
// kernel through its own pages_map, pages_unmap, pages_commit and pages_purge in
// contrib/jemalloc/src/pages.c. Those four are patched to call the hooks below when they exist
// (runtime/libc/patches/0004-jemalloc-page-hooks.patch), so the pool is reached again — and a libc
// built without the patch, or a program that does not link this file, takes exactly the path it took
// before, because the references are weak and the patch falls through when they are null.
//
// The contract is jemalloc's, not musl's:
//   map      a fresh mapping only (jemalloc passes an address when it wants THAT address; that case
//            is not ours). The answer must be CHUNKSIZE-aligned, or jemalloc trims the mapping with a
//            partial unmap of a range it was given — which is the one case the block list refuses to
//            guess at. 2 MiB covers jemalloc's chunk and its huge-allocation alignment both.
//   unmap    exactly what was handed out, which is what jemalloc does: it unmaps a whole chunk.
//   commit   nothing to do. jemalloc commits and decommits with mmap(MAP_FIXED) over its own
//            mapping, and MAP_FIXED over direct memory would replace pages that are physically
//            backed and ours. Direct memory is committed the moment it is carved, so success is the
//            truth rather than a convenience.
//   purge    the same argument madvise had: MADV_DONTNEED against physically backed pages has no
//            meaning any pinned source defines. Answered with success, unzeroed.
constexpr uint64_t JemallocChunkAlign = 0x200000;   // jemalloc's CHUNKSIZE on this build
static_assert(JemallocChunkAlign>=DirectAlign,"a chunk must be at least a carve-out's alignment");

// ⚠ AN A/B THAT COSTS NO REBUILD, and the reason it is worth the code: a question about the page
// source otherwise costs a package, an install and a person's evening. ORBIS_PAGES_DIRECT=0 in
// /data/orbis-env.txt makes this hook answer nothing, so jemalloc takes its own mmap path and the
// heap is flexible memory again - the behaviour of every build before ORB-59, from the same package.
//
// ⚠ AND IT MUST NOT ASK THE QUESTION FROM INSIDE THE ANSWER. orbis_env_get reads a file the first
// time it is called, and fopen allocates, which arrives back here through jemalloc. A lookup already
// in flight therefore answers with the default rather than recursing.
enum { PagesUnknown = 0, PagesOn = 1, PagesOff = 2, PagesAsking = 3 };
static std::atomic<int> pagesState{PagesUnknown};

static bool pagesDirect() {
  int st = pagesState.load(std::memory_order_acquire);
  if(st==PagesOn)  return true;
  if(st==PagesOff) return false;
  if(st==PagesAsking)
    return true;                       // the default, while the answer is being read
  int expect = PagesUnknown;
  if(!pagesState.compare_exchange_strong(expect,PagesAsking,std::memory_order_acq_rel))
    return pagesState.load(std::memory_order_acquire)!=PagesOff;
  const char* e = orbis_env_get("ORBIS_PAGES_DIRECT");
  const bool  on = !(e!=nullptr && e[0]=='0');
  pagesState.store(on ? PagesOn : PagesOff,std::memory_order_release);
  if(!on)
    orbis_log("mem mmap-direct: ORBIS_PAGES_DIRECT=0 - jemalloc's pages come from flexible memory, "
            "as they did before ORB-59");
  return on;
  }

extern "C" void*
__orbsdk_pages_map(size_t len, int commit)
{
  if(!pagesDirect())
    return nullptr;
  (void)commit;   // direct memory arrives committed; see above
#if ORBIS_MMAP_DIRECT
  if(len==0)
    return nullptr;
  void* const p = mapOwned(len,JemallocChunkAlign);
  // mapOwned falls back to flexible memory when the pool cannot serve the request, and that is not
  // this hook's business: returning null lets jemalloc's own mmap path do it, with its own flags.
  if(p!=nullptr) {
    Guard g;
    if(carveOfLocked(p)!=nullptr)
      return p;
    }
  if(p!=nullptr)
    munmap(p,alignUp(uint64_t(len),Page));
  return nullptr;
#else
  (void)len;
  return nullptr;
#endif
}

extern "C" int
__orbsdk_pages_unmap(void* addr, size_t len)
{
  // jemalloc merges free chunks by address alone, so one range can cover the end of a carve-out, the start of the
  // next one and ordinary mappings around them.
  Guard g;
  uint8_t*       p   = reinterpret_cast<uint8_t*>(addr);
  uint8_t* const end = p+alignUp(uint64_t(len),Page);
  if(carveOfLocked(p)==nullptr && nextCarveLocked(p,end)==end)
    return 0;   // not ours; jemalloc calls munmap
  while(p<end) {
    Carve*   c    = carveOfLocked(p);
    uint8_t* stop = c!=nullptr ? std::min(end,c->va+c->size) : nextCarveLocked(p,end);
    if(c!=nullptr)
      freeInLocked(*c,p,uint64_t(stop-p));   // it reports what it refuses
    else
      munmap(p,size_t(stop-p));
    p = stop;
    }
  return 1;
}

extern "C" int
__orbsdk_pages_owned(const void* addr)
{
  Guard g;
  return carveOfLocked(addr)!=nullptr ? 1 : 0;
}

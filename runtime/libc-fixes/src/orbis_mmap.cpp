// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The allocator's pages, taken from direct memory. jemalloc asks through the three hooks at the end of this file
// (runtime/libc/patches/0004-jemalloc-page-hooks.patch); a range this file refuses comes from jemalloc's own
// mmap. doc-25.
#include "orbis_mmap.h"

#include <orbis_log.h>
#include <orbis_system.h>

#include <sys/mman.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>

extern "C" void* __orbsdk_pages_map(size_t len, int commit);
extern "C" int   __orbsdk_pages_unmap(void* addr, size_t len);
extern "C" int   __orbsdk_pages_owned(const void* addr);
extern "C" void  __orbsdk_pages_release(void);

namespace {

constexpr uint64_t Page        = 0x4000;
constexpr uint64_t DirectAlign = 0x200000;     // of a carve-out, and jemalloc's CHUNKSIZE
constexpr uint64_t CarveBytes  = 128ull*1024*1024;
constexpr uint32_t MaxCarves   = 12;
constexpr uint64_t DirectCap   = uint64_t(MaxCarves)*CarveBytes;   // the rest is for the graphics driver
constexpr uint32_t MaxBlocks   = 1536;         // per carve-out; jemalloc's smallest request is 2 MiB

struct Block {
  uint64_t off;
  uint64_t size;
  uint32_t used;
  };

struct Carve {
  uint8_t* va;
  uint64_t size;
  off_t    phys;
  uint32_t n;
  Block    blk[MaxBlocks];
  };

// Zero before any constructor runs: the first mapping can be inside one.
Carve    carve[MaxCarves];
uint32_t carves = 0;

std::atomic<uint64_t> heldBytes{0};
std::atomic<uint64_t> liveBytes{0};
std::atomic<uint32_t> eventsLogged{0};

// A spinlock, because pthread_mutex_lock can allocate and this is the allocator's own path.
std::atomic<int> lockFlag{0};

struct Guard {
  Guard() {
    unsigned spins = 0;
    while(lockFlag.exchange(1,std::memory_order_acquire)!=0) {
      if(++spins<64) {
        __builtin_ia32_pause();
        } else {
        spins = 0;
        sceKernelUsleep(50);   // the owner can be inside sceKernelAllocateDirectMemory
        }
      }
    }
  ~Guard() { lockFlag.store(0,std::memory_order_release); }
  };

// What went wrong under the lock. It is logged after the lock is released, because the log is the program's
// function and may allocate.
struct Event {
  const char* what = nullptr;
  uint64_t    size = 0;
  int32_t     code = 0;

  void set(const char* w, uint64_t s, int32_t c=0) {
    if(what==nullptr) {
      what = w;
      size = s;
      code = c;
      }
    }

  void log() const {
    if(what==nullptr)
      return;
    const uint32_t n = eventsLogged.fetch_add(1,std::memory_order_relaxed)+1;
    if((n & (n-1))!=0)         // number 1, 2, 4, 8...
      return;
    orbis_log("mem pages: %s: %llu KiB, code 0x%08x; %llu KiB held, %llu KiB live",what,
              (unsigned long long)(size/1024),unsigned(code),
              (unsigned long long)(heldBytes.load(std::memory_order_relaxed)/1024),
              (unsigned long long)(liveBytes.load(std::memory_order_relaxed)/1024));
    }
  };

uint64_t alignUp(uint64_t v, uint64_t a) {
  return (v+a-1) & ~(a-1);
  }

// `align` is a power of two. A carve-out starts at a multiple of DirectAlign, so an aligned offset is an aligned
// address.
uint8_t* allocInLocked(Carve& c, uint64_t len, uint64_t align) {
  for(uint32_t i=0; i<c.n; ++i) {
    Block& b = c.blk[i];
    if(b.used!=0 || b.size<len)
      continue;
    const uint64_t aoff = alignUp(b.off,align);
    const uint64_t lead = aoff-b.off;
    if(lead!=0) {
      // The padding becomes a free block; the lead and the tail can need a slot each.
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

bool addCarveLocked(uint64_t need, Event& event) {
  const uint64_t len  = alignUp(std::max(need,CarveBytes),DirectAlign);
  const uint64_t held = heldBytes.load(std::memory_order_relaxed);
  if(carves>=MaxCarves || held+len>DirectCap) {
    event.set("the pool is full, so this comes from flexible memory",need);
    return false;
    }

  off_t   phys = 0;
  int32_t rc   = sceKernelAllocateDirectMemory(0,off_t(sceKernelGetDirectMemorySize()),size_t(len),
                                               size_t(DirectAlign),ORBIS_KERNEL_WB_ONION,&phys);
  if(rc!=0) {
    event.set("sceKernelAllocateDirectMemory failed",len,rc);
    return false;
    }
  // Write-back memory for the processor only: the graphics driver has its own.
  void* va = nullptr;
  rc = sceKernelMapDirectMemory(&va,size_t(len),ORBIS_KERNEL_PROT_CPU_RW,0,phys,size_t(DirectAlign));
  if(rc!=0) {
    event.set("sceKernelMapDirectMemory failed",len,rc);
    sceKernelReleaseDirectMemory(phys,size_t(len));
    return false;
    }

  Carve& c = carve[carves];
  c.va     = static_cast<uint8_t*>(va);
  c.size   = len;
  c.phys   = phys;
  c.n      = 1;
  c.blk[0] = {0,len,0};
  ++carves;                    // last: mmapDirectDescribe reads the table without the lock
  heldBytes.store(held+len,std::memory_order_relaxed);
  return true;
  }

// Makes a block start at `off`. False when the carve-out has no slot for it.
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

// Frees what is live in the range. jemalloc trims mappings and merges neighbours, so a range is not one block.
void freeInLocked(Carve& c, uint8_t* p, uint64_t len, Event& event) {
  const uint64_t off = uint64_t(p-c.va);
  if(!splitAtLocked(c,off) || !splitAtLocked(c,off+len)) {
    event.set("no block left to split, so a freed range is lost",len);
    return;
    }
  uint64_t freed = 0;
  for(uint32_t i=0; i<c.n; ++i) {
    Block& b = c.blk[i];
    if(b.used==0 || b.off<off || b.off+b.size>off+len)
      continue;
    b.used = 0;
    freed += b.size;
    }
  coalesceLocked(c);
  liveBytes.fetch_sub(freed,std::memory_order_relaxed);
  if(freed!=len)
    event.set("a freed range was partly free already",len-freed);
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

}

// Without the lock, because the caller is a signal handler and the faulting thread can own the lock. A race gives a
// wrong block in the message, never a read outside the table.
bool orbis::mmapDirectDescribe(const void* addr, MmapDirectSpan& out) {
  const uint8_t* p = static_cast<const uint8_t*>(addr);
  for(uint32_t i=0; i<carves && i<MaxCarves; ++i) {
    const Carve& c = carve[i];
    if(p<c.va || p>=c.va+c.size)
      continue;
    out        = {};
    out.index  = i+1;
    out.base   = c.va;
    out.size   = c.size;
    out.offset = uint64_t(p-c.va);
    for(uint32_t b=0; b<c.n && b<MaxBlocks; ++b) {
      const Block& blk = c.blk[b];
      if(out.offset<blk.off || out.offset>=blk.off+blk.size)
        continue;
      out.blockFound = true;
      out.blockUsed  = blk.used!=0;
      out.blockOff   = blk.off;
      out.blockSize  = blk.size;
      break;
      }
    return true;
    }
  return false;
  }

// A new range, aligned to a chunk and zero-filled, or null.
extern "C" void* __orbsdk_pages_map(size_t len, int /*commit*/) {
  if(len==0)
    return nullptr;
  const uint64_t want = alignUp(uint64_t(len),Page);
  uint8_t*       out  = nullptr;
  Event          event;
    {
    Guard g;
    for(uint32_t i=0; i<carves && out==nullptr; ++i)
      out = allocInLocked(carve[i],want,DirectAlign);
    if(out==nullptr && addCarveLocked(want,event))
      out = allocInLocked(carve[carves-1],want,DirectAlign);
    if(out!=nullptr)
      liveBytes.fetch_add(want,std::memory_order_relaxed);
    }
  event.log();
  // jemalloc takes a new range as zeroed, and a reused block is not.
  if(out!=nullptr)
    std::memset(out,0,size_t(want));
  return out;
  }

// 0 when nothing in the range is ours. One range can cover the end of a carve-out, the start of the next one and
// ordinary mappings around them, because jemalloc merges free chunks by address.
extern "C" int __orbsdk_pages_unmap(void* addr, size_t len) {
  Event event;
    {
    Guard          g;
    uint8_t*       p   = static_cast<uint8_t*>(addr);
    uint8_t* const end = p+alignUp(uint64_t(len),Page);
    if(carveOfLocked(p)==nullptr && nextCarveLocked(p,end)==end)
      return 0;
    while(p<end) {
      Carve*   c    = carveOfLocked(p);
      uint8_t* stop = c!=nullptr ? std::min(end,c->va+c->size) : nextCarveLocked(p,end);
      if(c!=nullptr)
        freeInLocked(*c,p,uint64_t(stop-p),event); else
        munmap(p,size_t(stop-p));
      p = stop;
      }
    }
  event.log();
  return 1;
  }

// jemalloc neither commits nor purges a range that is ours.
extern "C" int __orbsdk_pages_owned(const void* addr) {
  Guard g;
  return carveOfLocked(addr)!=nullptr ? 1 : 0;
  }

// The end of a module (runtime/crt/crtlib.c): nothing of it runs any more, and its malloc is gone with it.
extern "C" void __orbsdk_pages_release(void) {
  Guard g;
  while(carves>0) {
    const Carve& c = carve[--carves];
    sceKernelMunmap(c.va,size_t(c.size));
    sceKernelReleaseDirectMemory(c.phys,size_t(c.size));
    }
  heldBytes.store(0,std::memory_order_relaxed);
  liveBytes.store(0,std::memory_order_relaxed);
  }

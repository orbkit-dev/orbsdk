// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
#include "orbis_mem.h"
#include "orbis_mmap.h"

#include <orbis_log.h>

#include <errno.h>
#include <sys/types.h>

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <new>

// Bound to the libkernel exports by asm label rather than declared by name, for the same
// reason og_ps4_stat.cpp declares its own prototypes: the SDK header disagrees with the
// SDK, and here it cannot simply be shadowed - <orbis/libkernel.h> arrives transitively
// through ps4_app.h, so a second declaration of the same C++ name is a hard error.
//
//   sceKernelAvailableFlexibleMemorySize - the installed toolchain declares it
//     `(size_t)`, by value, which cannot be a query. Upstream OpenOrbis fixed that to
//     `(size_t*)` (oracle: OpenOrbis-PS4-Toolchain include/orbis/libkernel.h:55), and
//     that is the form used here.
//   sceKernelAvailableDirectMemorySize - BOTH copies declare the last two arguments by
//     value (`(off_t,off_t,size_t,off_t,size_t)`), which is the same defect and has no
//     corrected version anywhere in the oracle. The out-pointer form below is therefore
//     INFERRED, not cited; the return code is checked and a non-zero one is printed
//     rather than trusted, so a wrong guess reports itself instead of lying.
//   sceKernelGetDirectMemorySize - documented and used verbatim by the SDK's own sample
//     (`OO samples/_common/graphics.cpp:119`); aliased alongside the other two only so
//     that all three reads come from one place.
extern "C" {
int32_t ogFlexibleAvailable(size_t* out)
        __asm__("sceKernelAvailableFlexibleMemorySize");
int32_t ogDirectAvailable(off_t start, off_t end, size_t align,
                          off_t* physOut, size_t* sizeOut)
        __asm__("sceKernelAvailableDirectMemorySize");
size_t  ogDirectTotal(void)
        __asm__("sceKernelGetDirectMemorySize");
}

namespace {

std::atomic<int32_t>  flexQueryErr{0};
std::atomic<int>      oomAnnounced{0};

uint64_t flexAvailable() {
  size_t  v  = 0;
  int32_t rc = ogFlexibleAvailable(&v);
  flexQueryErr.store(rc,std::memory_order_relaxed);
  if(rc!=0)
    return 0;
  return v;
  }

uint64_t directAvailable(int32_t& rc) {
  off_t  phys = 0;
  size_t sz   = 0;
  rc = ogDirectAvailable(0,off_t(ogDirectTotal()),0x200000,&phys,&sz);
  return rc==0 ? uint64_t(sz) : 0;
  }

void report(const char* where) {
  const uint64_t flex   = flexAvailable();
  const int32_t  flexRc = flexQueryErr.load(std::memory_order_relaxed);

  int32_t        dRc    = 0;
  const uint64_t dAvail = directAvailable(dRc);
  const uint64_t dTotal = uint64_t(ogDirectTotal());

  if(flexRc!=0) {
    orbis_log("mem census v1 [%s]: flexible query FAILED rc=0x%08x - this build cannot see "
            "the pool musl allocates from",where,unsigned(flexRc));
    } else {
    orbis_log("mem census v1 [%s]: flexible avail %llu KiB",where,(unsigned long long)(flex/1024));
    }

  if(dRc!=0)
    orbis_log("mem census v1 [%s]: direct total %llu KiB, avail query rc=0x%08x (unread)",
            where,(unsigned long long)(dTotal/1024),unsigned(dRc));
  else
    orbis_log("mem census v1 [%s]: direct total %llu KiB, avail %llu KiB",
            where,(unsigned long long)(dTotal/1024),(unsigned long long)(dAvail/1024));

  // How much of the direct figure just printed is the mmap interposer's, and which of
  // the two pools musl is actually being fed from at this phase. Without it the direct
  // numbers above cannot be attributed between the GNM arenas and the CPU heap.
  orbis::mmapDirectReport(where);
  }

// The refusal. Everything below runs with malloc already returning null, so it must not
// allocate: whatever is registered must not allocate either - Tempest's ps4_log formats into a
// 512-byte stack buffer, which is why it can be registered here at all
// and the kernel queries write into locals.
void announceOom(size_t want, size_t align) {
  // Bounded, because a title that is out of memory tends to fail every allocation from
  // then on and a flood would push the first - the only informative one - off the wire.
  if(oomAnnounced.fetch_add(1,std::memory_order_relaxed)>=8)
    return;

  const uint64_t flex   = flexAvailable();
  const int32_t  flexRc = flexQueryErr.load(std::memory_order_relaxed);
  int32_t        dRc    = 0;
  const uint64_t dAvail = directAvailable(dRc);

  orbis_log("mem OUT OF MEMORY: operator new(%llu bytes, align %llu) returned null",
          (unsigned long long)want,(unsigned long long)align);
  orbis_log("mem OUT OF MEMORY:   flexible avail %llu KiB (rc=0x%08x)",
          (unsigned long long)(flex/1024),unsigned(flexRc));
  orbis_log("mem OUT OF MEMORY:   direct total %llu KiB, avail %llu KiB (rc=0x%08x)",
          (unsigned long long)(ogDirectTotal()/1024),
          (unsigned long long)(dAvail/1024),unsigned(dRc));
  orbis::mmapDirectReport("out of memory");
  }

void* allocPlain(size_t n) {
  return std::malloc(n!=0 ? n : 1);
  }

void* allocAligned(size_t n, size_t align) {
  // posix_memalign, and the point is that the pointers this hands out are freed by exactly the
  // routine that already frees the C++ runtime's. ⚠ THE EVIDENCE USED TO BE STATED BACKWARDS: it
  // said libc++.a's stdlib_new_delete.cpp.o has `U posix_memalign`. That object is in libc++ABI.a,
  // and its undefined list is malloc, free and aligned_alloc (ORB-64). Either call is safe here
  // because jemalloc frees both, which is the property that actually matters.
  void* p = nullptr;
  if(align<sizeof(void*))
    align = sizeof(void*);
  if(posix_memalign(&p,align,n!=0 ? n : 1)!=0)
    return nullptr;
  return p;
  }

}

void orbis::memCensus(const char* where) {
  report(where);
  }

// ------------------------------------------------------------ replaceable allocation
//
// libc++abi ships these as WEAK symbols (`W _Znwm` in its stdlib_new_delete.cpp.o), so a strong
// definition reached first simply wins. ⚠ THIS FILE IS AN ARCHIVE MEMBER AND THAT IS FINE - the
// comment used to say it had to be a source of the target instead. It is a member of
// liborbis-compat.a, which sits ahead of -lc++abi on the link line (scripts/build-sysroot.sh), so a
// program's own undefined `operator new` pulls THIS member first and libc++abi's weak definition is
// never reached. Verified with -Wl,--why-extract on tests/g1-smoke: main.o pulls orbis_mem.o for
// `operator new(unsigned long)`, and the linked image's _Znwm is ours (ORB-64). What it does depend
// on is that link order; -u would make it independent of it, as the other overrides are.
// The matching `operator delete`s are deliberately NOT replaced:
// libc++'s call free(), and everything below produces free-able pointers.
//
// Why replace them at all, when libc++'s own version already throws std::bad_alloc: it
// throws it without saying how many bytes were asked for, out of which pool, or how much
// of that pool was left - so the failure arrives at the catch site as the word "out of
// memory" and nothing else. That is precisely how the world-load failure of 2026-08-04
// reached the log.

void* operator new(std::size_t n) {
  if(void* p = allocPlain(n))
    return p;
  announceOom(n,0);
  throw std::bad_alloc();
  }

void* operator new[](std::size_t n) {
  if(void* p = allocPlain(n))
    return p;
  announceOom(n,0);
  throw std::bad_alloc();
  }

void* operator new(std::size_t n, std::align_val_t a) {
  if(void* p = allocAligned(n,static_cast<size_t>(a)))
    return p;
  announceOom(n,static_cast<size_t>(a));
  throw std::bad_alloc();
  }

void* operator new[](std::size_t n, std::align_val_t a) {
  if(void* p = allocAligned(n,static_cast<size_t>(a)))
    return p;
  announceOom(n,static_cast<size_t>(a));
  throw std::bad_alloc();
  }

void* operator new(std::size_t n, const std::nothrow_t&) noexcept {
  void* p = allocPlain(n);
  if(p==nullptr)
    announceOom(n,0);
  return p;
  }

void* operator new[](std::size_t n, const std::nothrow_t&) noexcept {
  void* p = allocPlain(n);
  if(p==nullptr)
    announceOom(n,0);
  return p;
  }

void* operator new(std::size_t n, std::align_val_t a, const std::nothrow_t&) noexcept {
  void* p = allocAligned(n,static_cast<size_t>(a));
  if(p==nullptr)
    announceOom(n,static_cast<size_t>(a));
  return p;
  }

void* operator new[](std::size_t n, std::align_val_t a, const std::nothrow_t&) noexcept {
  void* p = allocAligned(n,static_cast<size_t>(a));
  if(p==nullptr)
    announceOom(n,static_cast<size_t>(a));
  return p;
  }

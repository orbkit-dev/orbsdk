// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The allocator's anonymous pages, served out of direct memory instead of flexible memory.
//
// ⚠ EVERYTHING BELOW THE NEXT TWO SECTIONS WAS MEASURED AGAINST musl AND ITS MECHANISM IS GONE
// (ORB-58, ORB-59). The conclusions about granularity, exact-match unmap, the GNM allocator and
// thread safety still describe the code; the derivations quote a C library that is no longer in
// the link. Where a section is obsolete it now says so in its first line. The current contract is
// short and lives in two places: runtime/libc/patches/0004-jemalloc-page-hooks.patch, and the
// comment at the end of runtime/libc-fixes/src/orbis_mmap.cpp. ORB-64 carries moving this block
// into a document, which is where CLAUDE.md says it belongs.
//
// ------------------------------------------------------------------ why this exists
//
// A PS4 process has two disjoint budgets. Everything the allocator grows into is FLEXIBLE memory,
// and mmap(MAP_ANON) draws from it; DIRECT memory is physical, much larger, and reached only by
// sceKernelAllocateDirectMemory + sceKernelMapDirectMemory. Measured on the console 2026-08-04
// 15:50, OpenGothic loading NEWWORLD.ZEN: flexible gave the title 427008 KiB in all and ran out
// past 405 MiB, while direct had 4601856 KiB free and had not moved since startup - the healthy
// pool was not the pool that failed. Re-measured 2026-09-22 after the libc changed, with the same
// shape: flexible 0 KiB free, direct 3393536 KiB free and untouched, operator new returning null.
//
// So the memory exists; the allocator simply cannot reach it. This file makes it reachable.
//
// ------------------------------------------------- what is interposed, and why THAT
//
// Three weak hooks inside jemalloc's own page layer - __orbsdk_pages_map, __orbsdk_pages_unmap and
// __orbsdk_pages_owned - added to contrib/jemalloc/src/pages.c by
// runtime/libc/patches/0004-jemalloc-page-hooks.patch and defined at the end of
// runtime/libc-fixes/src/orbis_mmap.cpp. Weak, so a libc linked without this file takes pages.c's
// ordinary mmap path and the patch adds no behaviour of its own.
//
// Not `mmap`, for the same reason as before: everything that is NOT the allocator - an archive
// mapping, a file-backed mapping, the loader - must go to the kernel untouched, and hooking
// jemalloc's page layer rather than the public symbol makes that true by construction rather than
// by a filter. ⚠ AND NOT THE THREE musl NAMES THIS FILE USED TO DEFINE. It defined __mmap,
// __munmap and __madvise, which were musl's private linkage between its allocator and the kernel;
// jemalloc reaches the kernel through its own pages_map, so that route vanished with musl. The
// symbol-graph argument, the archive-extraction rule and the exact-tuple filter that went with it
// are all obsolete and were removed here rather than left to read as current.
//
// ------------------------------------------------ granularity: suballocate, not carve
//
// Direct memory carves at 2 MiB (`OO samples/_common/graphics.cpp:59,116-119`, the same quantum
// gnmallocator.cpp uses), and the allocator asks for many mappings, so one carve-out per mapping
// is not an option. The choice was a suballocator over a few large carve-outs versus a size
// threshold leaving small mappings on flexible memory.
//
// SUBALLOCATOR, and it is the cheaper answer under either allocator. ⚠ THE DERIVATION BELOW IS
// musl's: MMAP_THRESHOLD 0x38000 = 224 KiB (`cmpq $0x38001,%rbx` at malloc+0x51), every mapping
// rounded up to a 16 KiB page, so the smallest mapping it could ask for was 240 KiB and a
// threshold above 224 KiB would have declined to fix the bug, while a 2 MiB carve per 240 KiB
// mapping wastes 88%. jemalloc asks in 2 MiB chunks instead, which only makes the suballocator
// fit better: a 128 MiB carve-out holds 64 of them exactly.
//
// So: 128 MiB carve-outs, first-fit from an address-sorted block list per carve-out, 16 KiB
// granularity (a multiple of which every carve base already is, since 2 MiB is a multiple of
// 16 KiB - static_asserted rather than assumed, design point 7).
//
// ---------------------------------------------------------------- munmap and reuse
//
// The allocator unmaps EXACTLY what it was given, so an unmap is always (exact base, exact length)
// of a mapping this file handed out. ⚠ FOR musl THAT WAS READ OFF THE FREE PATH
// (`addq %rax,%rsi; subq %rax,%rdi; jmp __munmap` at free+0x20); for jemalloc it is the contract
// patch 0004 states and the hook enforces. Blocks are freed on that exact match and coalesced with
// both neighbours; a partial or unaligned unmap inside a carve-out is a case that cannot happen,
// so it is reported loudly and the block is LEAKED rather than guessed at. Handing an address back
// on a guess is the one outcome worse than losing it.
//
// A block is ZEROED before it is handed out, and that is a correctness requirement rather than
// hygiene: an allocator is entitled to assume a fresh anonymous mapping is zero filled, and both
// clients have been (musl's calloc skipped clearing for a mapped chunk entirely; jemalloc's
// arena_run_split_large_helper has a "the run is untouched, and therefore zeroed" branch). The
// zeroing is unconditional because no pinned source says whether
// sceKernelAllocateDirectMemory returns zeroed pages.
//
// ⚠ AND THAT ZEROING IS NOT WHAT MAKES calloc CORRECT ON A RUN jemalloc REUSES. It covers only a
// chunk freshly handed out. A run jemalloc already owns, dirties and reuses never comes back here,
// and is zeroed only because __orbsdk_pages_owned REFUSES the decommit, which sends jemalloc down
// its purge branch instead of stamping the run CHUNK_MAP_DECOMMITTED. Reporting success for a
// decommit is exactly what made calloc stop zeroing in ORB-63; patch 0004 carries the full reading.
//
// ⚠ OBSOLETE: __mremap and __madvise. Neither is hooked any more. musl's realloc of a mapped chunk
// degraded to malloc + memcpy + __munmap because mremap.lo was an ENOSYS stub, and __bin_chunk
// released the interior of a freed span with `__madvise(a, b-a, MADV_DONTNEED)`, which this file
// answered as a no-op inside a carve-out because direct-memory pages are physical and cannot be
// reclaimed by advice. That reasoning now lives in __orbsdk_pages_owned's answer to pages_purge:
// the pages stay, so they stay unzeroed.
//
// ------------------------------------------------- coexistence with the GNM allocator
//
// gnmallocator.cpp takes direct memory too, and grows at runtime. Its own hard ceiling
// is arithmetic, not a guess: gnmdevice.cpp:44-45 asks for a 16 MiB onion and a 96 MiB
// garlic arena, and gnmallocator.h:120 caps each bus at `MaxArenasPerBus = 4` carve-outs
// sized like the first, so it can never hold more than 4*16 + 4*96 = 448 MiB unless a
// single allocation exceeds an arena.
//
// This file is capped at 1536 MiB. Measured direct-memory free at the instant of the OOM
// was 4601856 KiB (4.39 GiB), so the cap leaves 2.89 GiB - six and a half times the GNM
// allocator's entire ceiling - and it is a cap on a pool that is grown ON DEMAND, one
// 128 MiB carve-out at a time, so a title that needs 300 MiB holds 384 MiB and not
// 1.5 GiB.
//
// Direct memory is physical, so a carve-out costs its full size the moment it is taken -
// there is no lazy population to hide behind (design point 6). That is the reason the
// reservation grows on demand instead of being taken up front, and the reason the cap is
// stated against a measured free figure rather than against the pool total.
//
// Carve-outs are never released. An allocator that retains its arenas - musl never returned
// heap-expansion mappings, and jemalloc keeps its chunks - means the first carve-out can never
// become empty anyway, and releasing a later one would buy direct memory that nothing measured is
// short of while adding an unmap/release path that, if it were ever wrong, would hand out an
// address whose pages are no longer ours.
//
// ------------------------------------------------------------------ thread safety
//
// malloc is called from every thread and the world load runs two async builders, so the
// block lists are under a lock - and it is a hand-rolled spin/yield lock rather than a
// pthread mutex for a specific reason: `pthread_mutex_lock` on this platform comes from
// libkernel, and a statically initialised mutex on a FreeBSD-derived libthr allocates on
// first lock. That allocation would arrive inside malloc, while malloc's own lock is
// held, through the very function it is trying to call. A lock that can call malloc
// cannot be the lock that malloc's mmap sits behind.
//
// For the same reason nothing on any path here allocates: no std::vector, no std::string,
// fixed-capacity arrays in .bss. `orbis_log` is safe to call from inside it - it formats into a
// 512-byte stack buffer and the C library's vsnprintf/vfprintf reference no allocator. ⚠ That last
// clause was verified against musl's archive (only vasprintf.lo pulled one in) and has NOT been
// re-verified against FreeBSD's libc; ORB-19.
//
// ------------------------------------------------------------------ turning it off
//
// -DORBIS_MMAP_DIRECT=0 at build time leaves the pool out: every hook compiles to `return nullptr`
// or `return 0`, which is the answer that tells jemalloc to use its own mmap path, so the
// allocator is served from flexible memory exactly as an unpatched libc would be. ⚠ NOT
// `return mmap(...)` any more, and there is no `build.sh --define` to set it with - that was the
// predecessor kit's driver. Pass it in CFLAGS.
#pragma once

#include <cstddef>

#ifndef ORBIS_MMAP_DIRECT
// On. A knob whose default is the configuration nobody would deliberately choose is how
// this project has already lost two console runs (conventions.md, "Defaults that every
// deliberate target overrides"): the fix has to be what a build gets without asking.
#define ORBIS_MMAP_DIRECT 1

#endif

namespace orbis {

// One line of interposer state, appended to a census. `where` is printed verbatim and
// should be the same phase name the census used. Allocates nothing and is safe to call
// after malloc has started returning null.
void mmapDirectReport(const char* where);

// What a single address is, in this file's terms. Filled by mmapDirectDescribe below.
//
// `index` numbers the carve-out from 1. The block fields describe the
// suballocated block the address falls in - and `blockUsed` is the field worth crossing a
// room for: an address inside a FREE block is a use-after-free, stated rather than
// inferred, which is otherwise one of the hardest things on this platform to prove.
struct MmapDirectSpan {
  unsigned           index;      // 1-based
  const void*        base;       // carve-out base
  unsigned long long size;       // carve-out size in bytes
  unsigned long long offset;     // addr - base
  bool               blockFound;
  bool               blockUsed;  // false == the address is inside memory that was FREED
  unsigned long long blockOff;   // block start, as an offset into the carve-out
  unsigned long long blockSize;
  };

// True if `addr` falls inside a carve-out this file handed out, with `out` filled in.
//
// ⚠ SAFE TO CALL FROM A SIGNAL HANDLER, AND THAT IS THE ONLY REASON IT EXISTS SEPARATELY
// FROM mmapDirectReport. It takes no lock, allocates nothing, and calls nothing that
// might: see the comment on the definition for why reading the table unlocked is sound
// and what it can and cannot get wrong.
bool mmapDirectDescribe(const void* addr, MmapDirectSpan& out);

}

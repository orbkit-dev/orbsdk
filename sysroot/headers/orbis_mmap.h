// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The allocator's anonymous pages, served out of direct memory instead of flexible memory.
//
// Why, what is interposed and why that rather than mmap, the granularity and the exact-match unmap
// rule, and which of those derivations no longer describe a library that is in the link: doc-25.
// ORB-77 moved 137 lines of it out of here, where CLAUDE.md says it does not belong.
//
// ⚠ The live contract is short and lives in two places, not here:
// runtime/libc/patches/0004-jemalloc-page-hooks.patch, and the comment at the end of
// runtime/libc-fixes/src/orbis_mmap.cpp.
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

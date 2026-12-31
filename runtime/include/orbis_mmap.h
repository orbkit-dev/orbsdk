// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// What the crash handler asks about the allocator's memory. Not installed.
#pragma once

#include <cstdint>

namespace orbis {

struct MmapDirectSpan {
  unsigned    index;        // of the carve-out, from 1
  const void* base;
  uint64_t    size;
  uint64_t    offset;       // of the address in the carve-out
  bool        blockFound;
  bool        blockUsed;    // false: the memory was freed
  uint64_t    blockOff;
  uint64_t    blockSize;
  };

// True when the address is in the allocator's memory. Takes no lock and allocates nothing.
bool mmapDirectDescribe(const void* addr, MmapDirectSpan& out);

}

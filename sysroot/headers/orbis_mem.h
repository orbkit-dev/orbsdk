// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The PS4's two memory pools, reported when an allocation fails. Direct memory is physical and
// mapped by hand (the GPU driver's arenas, and jemalloc's chunks through orbis_mmap's carve-outs,
// ORB-59); flexible memory is what plain mmap(MAP_ANON) draws from and is much smaller. A bad_alloc
// names one of them, never the console's total. Nothing here allocates: it runs after malloc failed.
#pragma once

namespace orbis {

// One census of both pools, labelled with `where`.
void memCensus(const char* where);

}

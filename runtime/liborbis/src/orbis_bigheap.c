// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// An on-demand libc heap, for a program that asks for it with
//
//   -Wl,-u,sceLibcHeapSize -Wl,-u,sceLibcHeapExtendedAlloc
//
// libSceLibcInternal looks both names up in the executable at load time; SIZE_MAX with extended
// allocation is the SDK's idiom for "grow as needed". The heap then competes with the GPU driver's
// direct memory, so it is opt-in. See doc-12.
#include <stddef.h>
#include <stdint.h>

__attribute__((visibility("default"))) size_t       sceLibcHeapSize          = SIZE_MAX;
__attribute__((visibility("default"))) unsigned int sceLibcHeapExtendedAlloc = 1;

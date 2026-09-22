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

// The same two objects under hidden names, which orbsdk's crt1 points the libc parameter's heap
// fields at (runtime/crt/crt1.c, ORB-36).
extern __attribute__((alias("sceLibcHeapSize"), visibility("hidden"))) size_t __orbsdk_libc_heap_size;
extern __attribute__((alias("sceLibcHeapExtendedAlloc"), visibility("hidden"))) unsigned int __orbsdk_libc_heap_extended;

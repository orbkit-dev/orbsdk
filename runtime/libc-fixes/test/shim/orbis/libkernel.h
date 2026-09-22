/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The console calls orbis_mmap.cpp makes, declared for a HOST build of the pool test
 * (mmap_pool_host.cpp). Not the SDK's header: this file exists so that the block-list allocator can
 * be exercised on a laptop, where a carve-out is an anonymous mmap and nothing is physical. ORB-59.
 */
#ifndef _ORBSDK_TEST_SHIM_LIBKERNEL_H
#define _ORBSDK_TEST_SHIM_LIBKERNEL_H
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#define ORBIS_KERNEL_PROT_CPU_RW 0x02
#define ORBIS_KERNEL_WB_ONION    0
#define SCE_KERNEL_WB_ONION      0

#ifdef __cplusplus
extern "C" {
#endif
int32_t sceKernelAllocateDirectMemory(off_t start, off_t end, size_t len, size_t align,
                                      int type, off_t *physOut);
int32_t sceKernelMapDirectMemory(void **addr, size_t len, int prot, int flags, off_t phys,
                                 size_t align);
int32_t sceKernelReleaseDirectMemory(off_t phys, size_t len);
int32_t sceKernelMunmap(void *addr, size_t len);
size_t  sceKernelGetDirectMemorySize(void);
int     sceKernelUsleep(unsigned int usec);
#ifdef __cplusplus
}
#endif
#endif

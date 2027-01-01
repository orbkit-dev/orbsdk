/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * libkernel's declarations for runtime/, on either console. Not installed. They are orbabi's; what orbabi does not have
 * yet is below, and doc-33 says where it comes from.
 */
#ifndef ORBSDK_ORBIS_SYSTEM_H
#define ORBSDK_ORBIS_SYSTEM_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <orbabi/libkernel.h>

/* Numbers that the consoles accept for cached memory of the CPU. Sony's names for them are not proved. */
#ifdef __PROSPERO__
#define ORBSDK_MEMORY_CACHED 0x0b
#else
#define ORBSDK_MEMORY_CACHED 0x00
#endif
#define ORBSDK_PROT_CPU_RW   0x03
#define ORBSDK_PROT_CPU_EXEC 0x04

#ifdef __PROSPERO__
/* The PlayStation 4's structure. */
typedef struct {
	uint64_t start;
	uint64_t end;
	uint64_t direct_memory_offset;
	int32_t protection;
	uint8_t unmeasured28[5];
	char name[32];
	uint8_t unmeasured65[7];
} SceKernelVirtualQueryInfo;

/* 0x58 bytes, where the PlayStation 4 writes 0x48. */
typedef struct {
	uint32_t app_id;
	uint8_t unmeasured4[12];
	char title_id[10];
	uint8_t unmeasured26[62];
} SceKernelAppInfo;

#ifdef __cplusplus
static_assert(sizeof(SceKernelVirtualQueryInfo) == 0x48 && offsetof(SceKernelVirtualQueryInfo, name) == 0x21,
    "not the measured structure");
static_assert(sizeof(SceKernelAppInfo) == 0x58, "sceKernelGetAppInfo writes 0x58 bytes");
#endif
#endif /* __PROSPERO__ */

/* The byte at 0x20 of SceKernelVirtualQueryInfo says what kind of memory it is. */
enum {
	ORBSDK_REGION_FLEXIBLE  = 1,
	ORBSDK_REGION_DIRECT    = 2,
	ORBSDK_REGION_STACK     = 4,
	ORBSDK_REGION_COMMITTED = 16,
};
static inline unsigned orbsdk_region_flags(const SceKernelVirtualQueryInfo *info)
{
	return info->unmeasured28[4];
}

#endif /* ORBSDK_ORBIS_SYSTEM_H */

/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * libkernel's declarations for runtime/, on either console. Not installed. The PlayStation 5's come from
 * orbabi, which has no structures and no constants; where those below come from is in doc-33.
 */
#ifndef ORBSDK_ORBIS_SYSTEM_H
#define ORBSDK_ORBIS_SYSTEM_H

#ifndef __PROSPERO__
#include <orbis/libkernel.h>
#else
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <prospero/libkernel.h>

/* What direct memory for the CPU is allocated as. The PlayStation 4's value under that name is 0. */
#define ORBIS_KERNEL_WB_ONION       0x0b
#define ORBIS_KERNEL_PROT_CPU_RW    0x03
#define ORBIS_KERNEL_PROT_CPU_EXEC  0x04

/* The PlayStation 4's structure with the PlayStation 4's names. */
typedef struct {
	void *unk01;		/* start */
	void *unk02;		/* end */
	off_t offset;
	int32_t unk04;		/* protection */
	int32_t unk05;		/* memory type */
	unsigned isFlexibleMemory : 1;
	unsigned isDirectMemory : 1;
	unsigned isStack : 1;
	unsigned isPooledMemory : 1;
	unsigned isCommitted : 1;
	char name[32];
} OrbisKernelVirtualQueryInfo;

/* 0x58 bytes, where the PlayStation 4 writes 0x48. */
typedef struct {
	int32_t AppId;
	int32_t Unk;
	char unk0x8[4];
	int32_t AppType;
	char TitleId[10];
	char unk0x1A[0x3e];
} OrbisAppInfo;

#ifdef __cplusplus
static_assert(sizeof(OrbisKernelVirtualQueryInfo) == 0x48 && offsetof(OrbisKernelVirtualQueryInfo, name) == 0x21,
    "not the measured structure");
static_assert(sizeof(OrbisAppInfo) == 0x58, "sceKernelGetAppInfo writes 0x58 bytes");
#endif
#endif /* __PROSPERO__ */

#endif /* ORBSDK_ORBIS_SYSTEM_H */

/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The PlayStation 5's process parameters, for crt1.c. Layouts and values were read off the 58 system
 * executables of firmware 13.60; a field called unknown has no known meaning. ORB-100; see doc-31.
 */
struct orbsdk_libc_param {
	uint64_t size;
	uint32_t entry_count;           /* 14 in all 58 */
	uint32_t unknown_0c;            /* 0 in all 58; 1 in titles that run, as on the PS4 */
	const size_t *heap_size;        /* 0x10 */
	const void *unknown_18;         /* null in all 58 */
	const unsigned int *heap_extended; /* 0x20 */
	const void *unknown_28;         /* null in 55 */
	const void *malloc_replace;     /* 0x30: a table of 0x78 bytes in all 58 */
	const void *new_replace;        /* 0x38: a table of 0xc0 bytes in all 58 */
	const void *unknown_40;
	const void *need_libc;          /* 0x48: imports Need_sceLibcInternal in all 58 */
	const void *unknown_50[11];
};
struct orbsdk_malloc_replace { uint64_t size; uint64_t unknown_08; const void *slot[13]; }; /* 2 in all 58 */
struct orbsdk_new_replace { uint64_t size; uint64_t unknown_08; const void *slot[22]; };     /* 3 in all 58 */
struct orbsdk_mem_param { uint64_t size; const void *slot[7]; };
struct orbsdk_fs_param { uint64_t size; const void *slot[3]; };
struct orbsdk_process_param {
	uint64_t size;
	uint32_t magic;                 /* "ORBI" */
	uint32_t entry_count;           /* 5 in all 58 */
	uint32_t unknown_10;            /* 0x13590001 in 55; the PS4's SDK version is here */
	uint32_t sdk_version;           /* 0x13600007 in 55, which is the firmware */
	const char *process_name;       /* 0x18: a string, or null in 17 */
	const char *main_thread_name;   /* 0x20: a string, or null in 17 */
	const void *unknown_28;         /* a number near 700 where it is set, in 12 */
	const void *unknown_30;         /* a size such as 0x400000 where it is set, in 9 */
	const struct orbsdk_libc_param *libc_param;   /* 0x38 */
	const struct orbsdk_mem_param *mem_param;     /* 0x40 */
	const struct orbsdk_fs_param *fs_param;       /* 0x48 */
	const void *unknown_50;         /* null in all 58 */
	uint64_t unknown_58;            /* 1 in 55, 0x311 in 2, 0 in 1 */
};
_Static_assert(sizeof(struct orbsdk_libc_param) == 0xa8, "libc param layout");
_Static_assert(sizeof(struct orbsdk_malloc_replace) == 0x78, "malloc replace layout");
_Static_assert(sizeof(struct orbsdk_new_replace) == 0xc0, "new replace layout");
_Static_assert(sizeof(struct orbsdk_mem_param) == 0x40, "mem param layout");
_Static_assert(sizeof(struct orbsdk_fs_param) == 0x20, "fs param layout");
_Static_assert(sizeof(struct orbsdk_process_param) == 0x60, "process param layout");
_Static_assert(offsetof(struct orbsdk_process_param, sdk_version) == 0x14, "SDK version offset");
_Static_assert(offsetof(struct orbsdk_process_param, libc_param) == 0x38, "libc param offset");
_Static_assert(offsetof(struct orbsdk_libc_param, need_libc) == 0x48, "need_libc offset");

#define ORBSDK_RELRO __attribute__((section(".data.rel.ro")))

/* libSceLibcInternal sets up its heap before the entry point, and the process stops if that fails. The
 * values are those of titles that run (doc-31); a program can define its own. */
__attribute__((weak, visibility("hidden"))) const size_t __orbsdk_libc_heap_size = 0x10000000;
__attribute__((weak, visibility("hidden"))) const unsigned int __orbsdk_libc_heap_extended = 1;

/* Without this import the console stops a title before its entry point (doc-31, section 6). */
#ifndef ORBSDK_CRT_NO_LIBC_INTERNAL
extern const int Need_sceLibcInternal;
#define ORBSDK_NEED_LIBC &Need_sceLibcInternal
#else
#define ORBSDK_NEED_LIBC 0
#endif

ORBSDK_RELRO static const struct orbsdk_malloc_replace _sceLibcMallocReplace = { sizeof _sceLibcMallocReplace, 2, { 0 } };
ORBSDK_RELRO static const struct orbsdk_new_replace _sceLibcNewReplace = { sizeof _sceLibcNewReplace, 3, { 0 } };
ORBSDK_RELRO static const struct orbsdk_libc_param _sceLibcParam = {
	.size = sizeof _sceLibcParam,
	.entry_count = 14,
	.unknown_0c = 1,
	.heap_size = &__orbsdk_libc_heap_size,
	.heap_extended = &__orbsdk_libc_heap_extended,
	.malloc_replace = &_sceLibcMallocReplace,
	.new_replace = &_sceLibcNewReplace,
	.need_libc = ORBSDK_NEED_LIBC,
};
ORBSDK_RELRO static const struct orbsdk_mem_param _sceKernelMemParam = { sizeof _sceKernelMemParam, { 0 } };
ORBSDK_RELRO static const struct orbsdk_fs_param _sceKernelFsParam = { sizeof _sceKernelFsParam, { 0 } };

__attribute__((section(".data.sce_process_param"), aligned(16), used))
static struct orbsdk_process_param _sceProcessParam = {
	.size = sizeof _sceProcessParam,
	.magic = 0x4942524f,            /* "ORBI" */
	.entry_count = 5,
	.unknown_10 = 0x13590001,
	.sdk_version = 0x13600007,
	.libc_param = &_sceLibcParam,
	.mem_param = &_sceKernelMemParam,
	.fs_param = &_sceKernelFsParam,
	.unknown_58 = 1,
};

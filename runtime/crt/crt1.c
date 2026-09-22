/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * crt1 for an executable: the process parameters the loader reads, and the C half of _start
 * (start.S). The start path follows FreeBSD lib/csu/amd64 (crt1_s.S, crtbegin.c) and hands over to
 * musl's __libc_start_main (src/env/__libc_start_main.c, v1.1.24), which runs _init and
 * .init_array once, then main, then exit. The parameter layouts are measured off a working
 * executable. ORB-36; provenance and measurements in doc-19.
 *
 * Probe knob: ORBSDK_CRT_ATEXIT_CLEANUP.
 */
#include <stddef.h>
#include <stdint.h>

/* --- process parameters: .data.sce_process_param, which create-fself makes PT_SCE_PROCPARAM --- */

/* Sony's libc refuses to start without it (PRX_RUNTIME_ERROR, measured); the malloc/new replace
 * table slots may be null (measured). */
struct orbsdk_libc_param {
	uint64_t size;
	uint32_t entry_count;           /* measured: 12 */
	uint32_t unknown_0c;            /* measured: 1 */
	const size_t *heap_size;        /* 0x10: sceLibcHeapSize */
	const void *unknown_18;
	const unsigned int *heap_extended; /* 0x20: sceLibcHeapExtendedAlloc */
	const void *unknown_28;
	const void *malloc_replace;     /* 0x30 */
	const void *new_replace;        /* 0x38 */
	const void *unknown_40[4];
	const void *malloc_replace_tls; /* 0x60 */
	const void *unknown_68[5];
};
struct orbsdk_mem_param { uint64_t size; const void *slot[5]; };
struct orbsdk_fs_param { uint64_t size; const void *slot[1]; };
struct orbsdk_process_param {
	uint64_t size;
	uint32_t magic;                 /* "ORBI" */
	uint32_t entry_count;
	uint64_t sdk_version;
	const void *unknown_18[4];
	const struct orbsdk_libc_param *libc_param;   /* 0x38 */
	const struct orbsdk_mem_param *mem_param;       /* 0x40: sceKernelMemParam */
	const struct orbsdk_fs_param *fs_param;        /* 0x48: sceKernelFsParam */
};
_Static_assert(sizeof(struct orbsdk_libc_param) == 0x90, "libc param layout");
_Static_assert(sizeof(struct orbsdk_process_param) == 0x50, "process param layout");

/* Hidden aliases of sceLibcHeapSize and sceLibcHeapExtendedAlloc, defined by liborbis's
 * orbis_bigheap.c when a program opts in to a larger libc heap (doc-12). Hidden and weak: without
 * the opt-in they are null and no import is made, and they leave the exported names exported. */
extern const size_t __orbsdk_libc_heap_size __attribute__((weak, visibility("hidden")));
extern const unsigned int __orbsdk_libc_heap_extended __attribute__((weak, visibility("hidden")));

/* Everything the process parameters point to sits in RELRO, as in working executables. */
#define ORBSDK_RELRO __attribute__((section(".data.rel.ro")))

ORBSDK_RELRO static const struct orbsdk_libc_param _sceLibcParam = {
	.size = sizeof _sceLibcParam,
	.entry_count = 12,
	.unknown_0c = 1,
	.heap_size = &__orbsdk_libc_heap_size,
	.heap_extended = &__orbsdk_libc_heap_extended,
};
ORBSDK_RELRO static const struct orbsdk_mem_param _sceKernelMemParam = { sizeof _sceKernelMemParam, { 0 } };
ORBSDK_RELRO static const struct orbsdk_fs_param _sceKernelFsParam = { sizeof _sceKernelFsParam, { 0 } };

__attribute__((section(".data.sce_process_param"), aligned(16), used))
static struct orbsdk_process_param _sceProcessParam = {
	.size = sizeof _sceProcessParam,
	.magic = 0x4942524f,            /* "ORBI" */
	.entry_count = 3,
	.sdk_version = 0x01000051,      /* create-fself overwrites it with its -sdkver (default this) */
	.libc_param = &_sceLibcParam,
	.mem_param = &_sceKernelMemParam,
	.fs_param = &_sceKernelFsParam,
};

/* crtbegin's handle for __cxa_atexit: null in an executable (FreeBSD crtbegin.c, !SHARED). */
__attribute__((visibility("hidden"))) void *__dso_handle = 0;

/* --- the start path ------------------------------------------------------------------------- */

int main(int, char **, char **);
int atexit(void (*)(void));
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(void), void (*)(void),
                      void (*)(void));

/* The loader's block, for probes and debugging. */
__attribute__((visibility("hidden"))) const long *__orbsdk_entry_ap;

#define ORBSDK_ARGC_MAX 256
#define ORBSDK_AT_NULL 0
#define ORBSDK_AT_PAGESZ 6

/* ap and cleanup as FreeBSD's _start receives them. musl finds envp after argv's null and the aux
 * vector after envp's, so it gets a copy of argv, an empty environment and the page size. The
 * frame lives until exit, as __libc_start_main does not return. cleanup is not registered unless
 * the probe knob asks. Built without a frame pointer: %rbp stays 0 from _start through exit, so the
 * kernel's crash report finds no frame chain to copy in (doc-19). */
__attribute__((noreturn, used, visibility("hidden")))
void __orbsdk_start(long *ap, void (*cleanup)(void))
{
	__orbsdk_entry_ap = ap;
#ifdef ORBSDK_CRT_ATEXIT_CLEANUP
	if (cleanup)
		atexit(cleanup);
#else
	(void)cleanup;
#endif
	int argc = (int)ap[0];
	char **argv = (char **)(ap + 1);
	if (argc < 0 || argc > ORBSDK_ARGC_MAX)
		argc = 0;
	char *vec[ORBSDK_ARGC_MAX + 6];
	int n = 0;
	for (; n < argc; n++)
		vec[n] = argv[n];
	vec[n++] = 0;                                   /* end of argv */
	vec[n++] = 0;                                   /* end of envp */
	vec[n++] = (char *)ORBSDK_AT_PAGESZ;
	vec[n++] = (char *)0x4000;                      /* ORBIS_ABI_PAGE_SIZE */
	vec[n++] = (char *)ORBSDK_AT_NULL;
	vec[n++] = 0;
	__libc_start_main(main, argc, vec, 0, 0, 0);
	__builtin_trap();
}

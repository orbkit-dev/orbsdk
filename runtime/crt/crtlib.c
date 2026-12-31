/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * crtlib for a loadable module (.prx): the module parameters, and DT_INIT / DT_FINI. The loader
 * calls _init at load and _fini at unload, never module_start, and does not walk .init_array
 * (measured). _init and __orbsdk_module_init run the constructors at most once. The destructor side
 * follows FreeBSD lib/csu/common/crtbegin.c (SHARED): the module's atexit handlers through its own
 * copy of the libc's __cxa_finalize, then .fini_array in reverse. ORB-36, ORB-57; see doc-19.
 */
#include <stdint.h>

/* .data.sce_module_param, which the post-link step turns into PT_SCE_MODULEPARAM (tools/orbis-elf.py
 * since ORB-26; create-fself before it, byte-identically). */
#ifdef __PROSPERO__
/* 581 modules of firmware 13.60 have these values, apart from the two version fields. doc-31 */
struct orbsdk_module_param {
	uint64_t size;
	uint32_t magic;
	uint32_t version;
	uint32_t unknown_10;            /* 0x13590001 in 560 */
	uint32_t sdk_version;           /* 0x13600007 in 540 */
	uint64_t unknown_18;            /* 1 or 0 */
};
_Static_assert(sizeof(struct orbsdk_module_param) == 0x20, "module param layout");
__attribute__((section(".data.sce_module_param"), aligned(16), used))
static struct orbsdk_module_param _sceModuleParam = {
	.size = sizeof _sceModuleParam,
	.magic = 0x3c13f4bf,
	.version = 3,
	.unknown_10 = 0x13590001,
	.sdk_version = 0x13600007,
	.unknown_18 = 1,
};
#else
struct orbsdk_module_param {
	uint64_t size;
	uint32_t magic;
	uint32_t version;
	uint64_t sdk_version;
};
__attribute__((section(".data.sce_module_param"), aligned(16), used))
static struct orbsdk_module_param _sceModuleParam = {
	.size = sizeof _sceModuleParam,
	.magic = 0x3c13f4bf,            /* a u32, with the u32 version behind it; read off working
	                                   modules, doc-22 section 6. tools/orbis-elf.py and
	                                   runtime/crt/check-elf.sh both hard-code the byte pattern,
	                                   so a change here has to move all three. */
	.version = 1,
	.sdk_version = 0x01000051,      /* measured in a working module */
};
#endif

/* A shared object's handle is its own address (FreeBSD crtbegin.c, SHARED). */
__attribute__((visibility("hidden"))) void *__dso_handle = &__dso_handle;

typedef void (*orbsdk_fn)(void);
extern const orbsdk_fn __init_array_start[] __attribute__((weak, visibility("hidden")));
extern const orbsdk_fn __init_array_end[] __attribute__((weak, visibility("hidden")));
extern const orbsdk_fn __fini_array_start[] __attribute__((weak, visibility("hidden")));
extern const orbsdk_fn __fini_array_end[] __attribute__((weak, visibility("hidden")));
/* The libc's atexit list, this module's own copy; linked only if something registered a handler.
   With no dso every handler runs: the list belongs to this module alone. */
extern void __cxa_finalize(void *) __attribute__((weak, visibility("hidden")));

/* What a module has only when it uses it: thread-local variables (crttls.o), malloc and a recompiler, whose memory nobody
 * else can release. The library's function replaces the empty one here. */
#define OPTIONAL __attribute__((weak, visibility("hidden")))
OPTIONAL void __orbsdk_tls_begin(void) {}
OPTIONAL void __orbsdk_tls_finish(void) {}
OPTIONAL void __orbsdk_pages_release(void) {}
OPTIONAL void __orbsdk_jit_release(void) {}

static int constructed, destructed;

__attribute__((noinline)) static void run_constructors(void)
{
	if (__atomic_exchange_n(&constructed, 1, __ATOMIC_ACQ_REL))
		return;
	__orbsdk_tls_begin();
	for (const orbsdk_fn *f = __init_array_start; f < __init_array_end; f++)
		(*f)();
}

/* DT_INIT. The PlayStation 5 unloads a module whose _init does not return 0 (error 0x80020064, doc-19). */
int _init(void)
{
	run_constructors();
	return 0;
}

/* DT_FINI: only what _init set up, and only once. */
int _fini(void)
{
	if (!__atomic_load_n(&constructed, __ATOMIC_ACQUIRE) ||
	    __atomic_exchange_n(&destructed, 1, __ATOMIC_ACQ_REL))
		return 0;
	if (__cxa_finalize)
		__cxa_finalize(0);
	for (const orbsdk_fn *f = __fini_array_end; f > __fini_array_start;)
		(*--f)();
	__orbsdk_jit_release();
	__orbsdk_pages_release();
	__orbsdk_tls_finish();
	return 0;
}

/* For a loader that does not call DT_INIT; returns 0. Safe after _init. */
__attribute__((visibility("default"))) int32_t __orbsdk_module_init(void)
{
	run_constructors();
	return 0;
}

/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * crtlib for a loadable module (.prx): the module parameters, and DT_INIT / DT_FINI. The loader
 * calls _init at load and _fini at unload, never module_start, and does not walk .init_array
 * (measured). _init and __orbsdk_module_init run the constructors at most once. The destructor side
 * follows FreeBSD lib/csu/common/crtbegin.c (SHARED) with musl's exit order (src/exit/exit.c):
 * atexit handlers, then .fini_array in reverse. ORB-36; see doc-19.
 */
#include <stdint.h>

/* .data.sce_module_param, which create-fself turns into the module-param segment. */
struct orbsdk_module_param {
	uint64_t size;
	uint32_t magic;
	uint32_t version;
	uint64_t sdk_version;
};
__attribute__((section(".data.sce_module_param"), aligned(16), used))
static struct orbsdk_module_param _sceModuleParam = {
	.size = sizeof _sceModuleParam,
	.magic = 0x3c13f4bf,
	.version = 1,
	.sdk_version = 0x01000051,      /* measured in a working module */
};

/* A shared object's handle is its own address (FreeBSD crtbegin.c, SHARED). */
__attribute__((visibility("hidden"))) void *__dso_handle = &__dso_handle;

typedef void (*orbsdk_fn)(void);
extern const orbsdk_fn __init_array_start[] __attribute__((weak, visibility("hidden")));
extern const orbsdk_fn __init_array_end[] __attribute__((weak, visibility("hidden")));
extern const orbsdk_fn __fini_array_start[] __attribute__((weak, visibility("hidden")));
extern const orbsdk_fn __fini_array_end[] __attribute__((weak, visibility("hidden")));
/* musl's atexit list, this module's own copy; linked only if something registered a handler. */
extern void __funcs_on_exit(void) __attribute__((weak, visibility("hidden")));

static int constructed, destructed;

__attribute__((noinline)) static void run_constructors(void)
{
	if (__atomic_exchange_n(&constructed, 1, __ATOMIC_ACQ_REL))
		return;
	for (const orbsdk_fn *f = __init_array_start; f < __init_array_end; f++)
		(*f)();
}

/* DT_INIT. */
void _init(void)
{
	run_constructors();
}

/* DT_FINI: only what _init set up, and only once. */
void _fini(void)
{
	if (!__atomic_load_n(&constructed, __ATOMIC_ACQUIRE) ||
	    __atomic_exchange_n(&destructed, 1, __ATOMIC_ACQ_REL))
		return;
	if (__funcs_on_exit)
		__funcs_on_exit();
	for (const orbsdk_fn *f = __fini_array_end; f > __fini_array_start;)
		(*--f)();
}

/* For a loader that does not call DT_INIT; returns 0. Safe after _init. */
__attribute__((visibility("default"))) int32_t __orbsdk_module_init(void)
{
	run_constructors();
	return 0;
}

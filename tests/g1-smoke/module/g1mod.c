/* A loadable module for the smoke test. Its constructors count themselves; the smoke test reads the
 * count before and after calling crtlib's __orbsdk_module_init, and calls a C function in it.
 *
 * SPDX-License-Identifier: MIT
 */
#include <stdio.h>

volatile int g1mod_ctor_runs;              /* volatile: the optimiser must not fold the constructor away */
static char g_buf[32];

__attribute__((constructor)) static void g1mod_ctor(void) { g1mod_ctor_runs += 1; }

__attribute__((visibility("default"))) int g1mod_inits(void) { return g1mod_ctor_runs; }

/* libc inside the module: snprintf. */
__attribute__((visibility("default"))) const char *g1mod_text(void)
{
	snprintf(g_buf, sizeof g_buf, "module says %d", 6 * 7);
	return g_buf;
}

/* Unload: a destructor writes into the loading program's memory, if the loader calls DT_FINI. */
static volatile int *g_sink;
__attribute__((visibility("default"))) void g1mod_set_sink(volatile int *sink) { g_sink = sink; }
__attribute__((destructor)) static void g1mod_dtor(void) { if (g_sink) *g_sink += 1; }

/* ⚠ THE MODULE'S THREAD-LOCALS, WHICH ARE THE LOADER'S TO PLACE SINCE ORB-62 AND WERE NOT BEFORE.
 *
 * Until ORB-62 a .prx was linked -pie, so lld resolved every thread-local access in it to local-exec
 * and the module's thread-locals landed inside the EXECUTABLE's static TLS block. Now the module is
 * linked -shared, the accesses go through __tls_get_addr with DTPMOD64 relocations, and the loader
 * decides where the block lives.
 *
 * That moves the risk rather than removing it, and this function is where the console answers it. A
 * DTV is per thread and is built when the thread starts. A module loaded by
 * sceKernelLoadStartModule AFTER a thread exists has no slot in that thread's DTV, so
 * __tls_get_addr has to grow it — on this platform, in libkernel's code, which we cannot read. The
 * three cases that can differ are a thread started before the load, the loading thread itself, and
 * a thread started after, and only hardware can tell them apart.
 *
 * Returns a bitmask so one call reports which part failed rather than just failing:
 *   1  the module's own thread-local round-trips a value
 *   2  malloc inside the module works - jemalloc reaches __je_tsd_tls through __tls_get_addr on
 *      every call, so this is the one that fails if the DTV entry is wrong
 *   4  snprintf inside the module works - the locale is two more thread-locals (__thread_locale,
 *      _ThreadRuneLocale), and it is what read back as 0x1c1 when the layouts collided
 */
#include <stdlib.h>
#include <string.h>

__thread volatile unsigned long g1mod_tls_own;

__attribute__((visibility("default"))) int g1mod_tls_check(unsigned long mark)
{
	int   got = 0;
	char  line[48];
	void *p;

	g1mod_tls_own = mark;
	if (g1mod_tls_own == mark)
		got |= 1;

	/* 64 bytes is a small-class allocation, which is the path through the thread cache and so
	 * through __je_tsd_tls. Written to, because a wrong tsd can return a pointer that only faults
	 * when it is used. */
	p = malloc(64);
	if (p) {
		memset(p, 0x5a, 64);
		if (((unsigned char *)p)[63] == 0x5a)
			got |= 2;
		free(p);
	}

	snprintf(line, sizeof line, "%lu", mark);
	if (strtoul(line, NULL, 10) == mark)
		got |= 4;

	return got;
}

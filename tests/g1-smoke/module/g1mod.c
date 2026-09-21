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

/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A loadable module with C, C++, a constructor, a destructor and thread-local variables; modules.cpp loads it.
 */
#include <stdio.h>

volatile int testmod_ctor_runs;              /* volatile: the optimiser must not fold the constructor away */
static char g_buf[32];

__attribute__((constructor)) static void testmod_ctor(void) { testmod_ctor_runs += 1; }

__attribute__((visibility("default"))) int testmod_inits(void) { return testmod_ctor_runs; }

/* libc inside the module: snprintf. */
__attribute__((visibility("default"))) const char *testmod_text(void)
{
	snprintf(g_buf, sizeof g_buf, "module says %d", 6 * 7);
	return g_buf;
}

/* Unload: a destructor writes into the loading program's memory, if the loader calls DT_FINI. */
static volatile int *g_sink;
__attribute__((visibility("default"))) void testmod_set_sink(volatile int *sink) { g_sink = sink; }
__attribute__((destructor)) static void testmod_dtor(void) { if (g_sink) *g_sink += 1; }

/* The module's thread-local variables are the loader's to place (decision-24), and a thread that is older than the module
 * has no place for them yet. A bit for each part that works: 1 the module's own variable, 2 malloc, whose cache is
 * thread-local, 4 snprintf, whose locale is. */
#include <stdlib.h>
#include <string.h>

__thread volatile unsigned long testmod_tls_own;

__attribute__((visibility("default"))) int testmod_tls_check(unsigned long mark)
{
	int   got = 0;
	char  line[48];
	void *p;

	testmod_tls_own = mark;
	if (testmod_tls_own == mark)
		got |= 1;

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

/* Memory that the module never frees itself: malloc's, and a recompiler's. */
#include <orbis_jit.h>
__attribute__((visibility("default"))) int testmod_keep_memory(void)
{
	char *p = malloc(3 << 20), *code = orbis_jit_alloc(4096, 0);
	if (!p || !code)
		return 0;
	memset(p, 1, 3 << 20);
	return 1;
}

/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A module that uses a function and an object of the program that loads it. decision-23.
 */
#include <stdio.h>

/* The program's own, from the stub that build.sh makes of its exports. */
extern int test_host_add(int a, int b);
extern int test_host_datum;

#define WANT_ADD   (0x5a5a00 + 40 + 2)
#define WANT_DATUM 0x0badf00d

/* Returns a bitmask: 1 the call bound and answered, 2 the object bound and read. 3 is the pass. */
__attribute__((visibility("default"))) int importer_host(char *out, int n)
{
	const int sum = test_host_add(40, 2);
	const int datum = test_host_datum;
	const int ok = (sum == WANT_ADD) | ((datum == WANT_DATUM) << 1);
	snprintf(out, (size_t)n, "add(40,2)=0x%x datum=0x%x", (unsigned)sum, (unsigned)datum);
	return ok;
}

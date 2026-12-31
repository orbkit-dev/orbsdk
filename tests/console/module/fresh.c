/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A module that only has thread-local variables, built with two sizes; modules.cpp loads one after the other.
 */
#include <string.h>

__thread volatile unsigned char fresh_set[FRESH_SIZE] = {[0 ... FRESH_SIZE - 1] = 0x5c};
__thread volatile unsigned char fresh_zero[FRESH_SIZE];

/* The number of bytes that do not have their first value, and then none of them has it. */
__attribute__((visibility("default"))) int fresh_check(unsigned long unused)
{
	int wrong = 0;
	(void)unused;
	for (int i = 0; i < FRESH_SIZE; i++) {
		wrong += (fresh_set[i] != 0x5c) + (fresh_zero[i] != 0);
		fresh_set[i] = fresh_zero[i] = 1;
	}
	return wrong;
}

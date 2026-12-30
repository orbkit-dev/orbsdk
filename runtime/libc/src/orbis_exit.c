/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The last step of exit(). See doc-38.
 */
#include <stddef.h>
#include <unistd.h>

int sceSystemServiceLoadExec(const char *path, char *const *arguments);

void __orbsdk_exit(int status) __attribute__((noreturn));

/* Ends the title without a crash report when the program succeeded. A failure keeps the report. */
void
__orbsdk_exit(int status)
{
	if (status == 0)
		(void)sceSystemServiceLoadExec("exit", NULL);	/* returns only when it fails */
	_exit(status);
}

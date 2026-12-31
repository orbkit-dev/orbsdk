/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * What a program says before abort(). The C and C++ libraries write it to descriptor 2, which goes nowhere on the
 * PlayStation 4, so these functions replace theirs and write to the console's log. decision-20.
 */
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

#include <orbis_system.h>

#include "orbis_report.h"

static void report(const char *tag, const char *format, va_list args)
{
	char line[1024];
	int n = snprintf(line, sizeof(line), "[orbis] %s: ", tag);

	if (n < 0 || n > (int)sizeof(line) - 2)
		n = 0;
	int m = vsnprintf(line + n, sizeof(line) - (size_t)n - 1, format, args);
	if (m > 0)
		n = m < (int)sizeof(line) - n - 1 ? n + m : (int)sizeof(line) - 2;
	line[n] = '\n';
	line[n + 1] = '\0';
	sceKernelDebugOutText(0, line);
}

void orbis_report(const char *tag, const char *format, ...)
{
	va_list args;

	va_start(args, format);
	report(tag, format, args);
	va_end(args);
}

/* libc++abi's, for an uncaught exception, a pure virtual call and the like. */
void __abort_message(const char *format, ...)
{
	va_list args;

	va_start(args, format);
	report("libc++abi", format, args);
	va_end(args);
	abort();
}

void __assert(const char *func, const char *file, int line, const char *expr)
{
	orbis_report("assert", "%s:%d: %s: assertion failed: %s", file ? file : "?", line, func ? func : "?",
	    expr ? expr : "?");
	abort();
}

/* The caller's address is on the stack even without a frame pointer. The second address is this image's own, so
 * that the caller can be found in the ELF file. */
void abort(void)
{
	sigset_t set;

	orbis_report("abort", "called from %p; orbis_report is at %p in this image", __builtin_return_address(0),
	    (void *)&orbis_report);
	sigemptyset(&set);
	sigaddset(&set, SIGABRT);
	sigprocmask(SIG_UNBLOCK, &set, NULL);
	raise(SIGABRT);
	signal(SIGABRT, SIG_DFL);
	raise(SIGABRT);
	_Exit(134);
}

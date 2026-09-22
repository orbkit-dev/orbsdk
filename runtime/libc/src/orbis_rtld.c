/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The runtime linker's entry points FreeBSD's libc calls and libkernel does not export. Sony's
 * loader is not rtld and answers none of these; each takes the path the libc already has for "no
 * answer". ORB-56, doc-21.
 */
#include <sys/types.h>
#include <sys/mman.h>
#include <dlfcn.h>
#include <link.h>

/* No address is attributed to a module, so __cxa_finalize(dso) runs only the handlers registered
   with that exact dso (stdlib/atexit.c) and __cxa_thread_atexit keeps no module alive. */
int
_rtld_addr_phdr(const void *addr, struct dl_phdr_info *phdr_info)
{
	(void)addr;
	(void)phdr_info;
	return (0);
}

/* The stack protection the loader gives threads; nothing here makes stacks executable. */
int
_rtld_get_stack_prot(void)
{
	return (PROT_READ | PROT_WRITE);
}

/* libc_dlopen.c reports through this; libkernel's dlerror is the one a program reads. */
void
_rtld_error(const char *fmt, ...)
{
	(void)fmt;
}

dlfunc_t
dlfunc(void *handle, const char *symbol)
{
	union {
		void *d;
		dlfunc_t f;
	} rv;

	rv.d = dlsym(handle, symbol);
	return (rv.f);
}

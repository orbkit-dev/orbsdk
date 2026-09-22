/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The body of every syscall libkernel does not export: runtime/libc/sys/syscalls.tab marks them
 * enosys, and their generated entry points jump here. ORB-56, doc-21.
 */
#include <errno.h>

long
__orbsdk_enosys(void)
{
	errno = ENOSYS;
	return (-1);
}

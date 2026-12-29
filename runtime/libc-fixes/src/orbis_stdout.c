/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The PlayStation 5 only: what a program writes to descriptors 1 and 2 goes to klog. The console opens both
 * on a device that accepts everything and shows nothing. See doc-33, section 4.
 */
#include <errno.h>
#include <limits.h>
#include <stddef.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <unistd.h>

#include <orbis_system.h>

/* The descriptor is still the one the process started with, and not a file that the program put there. */
static int goes_nowhere(int fd)
{
	struct stat st;
	const int saved = errno;
	const int nowhere = (fd == 1 || fd == 2) && fstat(fd, &st) == 0 && S_ISCHR(st.st_mode) && st.st_rdev == 0;
	errno = saved;
	return nowhere;
}

/* The debug channel takes a string, so zero bytes are left out. */
static void to_klog(const char *p, size_t n)
{
	char part[256];
	size_t used = 0;
	for (size_t i = 0; i < n; i++) {
		if (p[i])
			part[used++] = p[i];
		if (used && (used == sizeof part - 1 || i == n - 1)) {
			part[used] = 0;
			sceKernelDebugOutText(0, part);
			used = 0;
		}
	}
}

static ssize_t result(int64_t rc)
{
	if (rc >= 0)
		return (ssize_t)rc;
	errno = ((uint32_t)rc >> 16) == 0x8002 ? (int)(rc & 0xffff) : EIO;
	return -1;
}

ssize_t _write(int fd, const void *p, size_t n)
{
	if (!goes_nowhere(fd))
		return result(sceKernelWrite(fd, p, n));
	to_klog(p, n);
	return (ssize_t)n;
}

ssize_t _writev(int fd, const struct iovec *v, int count)
{
	if (!goes_nowhere(fd))
		return result(sceKernelWritev(fd, v, count));
	if (count <= 0 || count > IOV_MAX) {
		errno = EINVAL;
		return -1;
	}
	ssize_t n = 0;
	for (int i = 0; i < count; i++) {
		to_klog(v[i].iov_base, v[i].iov_len);
		n += (ssize_t)v[i].iov_len;
	}
	return n;
}

ssize_t write(int fd, const void *p, size_t n) { return _write(fd, p, n); }
ssize_t writev(int fd, const struct iovec *v, int count) { return _writev(fd, v, count); }

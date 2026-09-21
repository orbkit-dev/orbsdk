// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* ENODATA, which FreeBSD's errno table (this platform's) does not have. Code written against Linux or
 * POSIX XSR needs the name; Mesa's amdgpu winsys compares a return value against it.
 *
 * Its value is one no other errno constant has, libc++'s fallback: a switch over errno that lists
 * ENODATA beside ECONNREFUSED (dr_flac, dr_wav) must compile. Nothing on this kernel returns it.
 * ORB-47.
 */
#ifndef _ORBIS_COMPAT_ERRNO_H
#define _ORBIS_COMPAT_ERRNO_H

#include_next <errno.h>

#ifndef ENODATA
#define ENODATA 9919
#endif

#endif /* _ORBIS_COMPAT_ERRNO_H */

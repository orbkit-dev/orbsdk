/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * FreeBSD keeps the byte-order names in <sys/endian.h> and ships no <endian.h>; glibc, musl and
 * every port written against them include <endian.h>. This is that name (ORB-58, decision-21).
 */
#ifndef _ORBSDK_ENDIAN_H_
#define _ORBSDK_ENDIAN_H_
#include <sys/endian.h>
#endif

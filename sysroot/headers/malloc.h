/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * FreeBSD's <malloc.h> is two lines of #error telling the reader to include <stdlib.h>. That is good
 * advice for code being written and no help at all to a port that already includes it: the build
 * stops on a header whose whole content is a complaint. This is the header the code expects —
 * <stdlib.h> for the allocator, <malloc_np.h> for malloc_usable_size, which is what such a port
 * reaches for next (ORB-58, decision-21).
 */
#ifndef _ORBSDK_MALLOC_H_
#define _ORBSDK_MALLOC_H_
#include <stdlib.h>
#include <malloc_np.h>
#endif

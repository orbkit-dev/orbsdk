// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* FreeBSD's <malloc_np.h>: the non-portable allocator interface. Code that sees __FreeBSD__ includes
 * it for malloc_usable_size, which libc.a defines. ORB-47.
 */
#ifndef _ORBSDK_MALLOC_NP_H
#define _ORBSDK_MALLOC_NP_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

size_t malloc_usable_size(void *);

#ifdef __cplusplus
}
#endif

#endif /* _ORBSDK_MALLOC_NP_H */

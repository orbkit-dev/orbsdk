// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* PTHREAD_STACK_MIN at the kernel's minimum. The SDK's header says 2048, and
 * pthread_attr_setstacksize refuses every size below 16384 with EINVAL (doc-8, ORB-44).
 */
#ifndef _ORBSDK_LIMITS_H
#define _ORBSDK_LIMITS_H

#include_next <limits.h>

#undef PTHREAD_STACK_MIN
#define PTHREAD_STACK_MIN 16384

#endif /* _ORBSDK_LIMITS_H */

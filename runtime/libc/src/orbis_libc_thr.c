/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * What FreeBSD's libthr gives its libc and libkernel does not export: the spinlock behind
 * _SPINLOCK, and the cancellation brackets around libc-implemented cancellation points. ORB-56,
 * doc-21.
 */
#include <sched.h>
#include "spinlock.h"

/* spare1 is the lock word; libthr uses the same struct as a key into a lock pool. */
void
__orbsdk_spinlock(spinlock_t *lck)
{
	unsigned spins = 0;

	while (__atomic_exchange_n(&lck->spare1, 1, __ATOMIC_ACQUIRE) != 0) {
		while (__atomic_load_n(&lck->spare1, __ATOMIC_RELAXED) != 0) {
			if (++spins < 100)
				__builtin_ia32_pause();
			else
				sched_yield();
		}
	}
}

void
__orbsdk_spinunlock(spinlock_t *lck)
{
	__atomic_store_n(&lck->spare1, 0, __ATOMIC_RELEASE);
}

/* A thread is cancelled only at libkernel's own cancellation points. */
void _pthread_cancel_enter(int maycancel) { (void)maycancel; }
void _pthread_cancel_leave(int maycancel) { (void)maycancel; }

/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * What FreeBSD's libthr gives its libc and libkernel does not export: the spinlock behind
 * _SPINLOCK, and the cancellation brackets around libc-implemented cancellation points. ORB-56,
 * doc-21.
 */
#include <pthread.h>
#include <sched.h>
#include "spinlock.h"

/* jemalloc initialises its mutexes through this (its mutex.c), so that a libc which allocates
   inside pthread_mutex_init does not recurse. libkernel's pthread_mutex_init does not allocate
   through this libc, so the callback is unused and the mutex is a real one. Without this the
   allocator ran on mutexes that were never initialised. ORB-57. */
int
__orbsdk_mutex_init_calloc_cb(pthread_mutex_t *mutex, void *(*calloc_cb)(size_t, size_t))
{
	(void)calloc_cb;
	return (pthread_mutex_init(mutex, NULL));
}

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

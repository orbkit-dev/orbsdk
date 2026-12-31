/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The libc's interposing table, which FreeBSD's libthr overwrites with its cancellation-aware
 * functions. libkernel is that libthr and never sees this table, so its slots name libkernel's
 * functions directly; the rest are orbsdk's. ORB-56, doc-21.
 */
#include <sys/types.h>
#include <sys/event.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <aio.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <termios.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>
#include "libc_private.h"
#include "spinlock.h"

int __libc_system(const char *);
int __libc_tcdrain(int);
void __orbsdk_spinlock(spinlock_t *);
void __orbsdk_spinunlock(spinlock_t *);
int __orbsdk_mutex_init_calloc_cb(pthread_mutex_t *, void *(*)(size_t, size_t));
/* The runtime linker calls these two, and there is none here. A loadable module has no static TLS (decision-24). */
static void map_stacks_exec(void) {}
static void distribute_static_tls(void) {}

#define SLOT(a, b) [INTERPOS_##a] = (interpos_func_t)b
interpos_func_t __libc_interposing[INTERPOS_MAX] = {
	SLOT(accept, accept),
	SLOT(accept4, accept4),
	SLOT(aio_suspend, aio_suspend),
	SLOT(close, close),
	SLOT(connect, connect),
	SLOT(fcntl, fcntl),
	SLOT(fsync, fsync),
	SLOT(fork, fork),
	SLOT(msync, msync),
	SLOT(nanosleep, nanosleep),
	SLOT(openat, openat),
	SLOT(poll, poll),
	SLOT(pselect, pselect),
	SLOT(read, read),
	SLOT(readv, readv),
	SLOT(recvfrom, recvfrom),
	SLOT(recvmsg, recvmsg),
	SLOT(select, select),
	SLOT(sendmsg, sendmsg),
	SLOT(sendto, sendto),
	SLOT(setcontext, setcontext),
	SLOT(sigaction, sigaction),
	SLOT(sigprocmask, sigprocmask),
	SLOT(sigsuspend, sigsuspend),
	SLOT(sigwait, sigwait),
	SLOT(sigtimedwait, sigtimedwait),
	SLOT(sigwaitinfo, sigwaitinfo),
	SLOT(swapcontext, swapcontext),
	SLOT(system, __libc_system),
	SLOT(tcdrain, __libc_tcdrain),
	SLOT(wait4, wait4),
	SLOT(write, write),
	SLOT(writev, writev),
	SLOT(_pthread_mutex_init_calloc_cb, __orbsdk_mutex_init_calloc_cb),
	SLOT(spinlock, __orbsdk_spinlock),
	SLOT(spinunlock, __orbsdk_spinunlock),
	SLOT(kevent, kevent),
	SLOT(wait6, wait6),
	SLOT(ppoll, ppoll),
	SLOT(map_stacks_exec, map_stacks_exec),
	SLOT(fdatasync, fdatasync),
	SLOT(clock_nanosleep, clock_nanosleep),
	SLOT(distribute_static_tls, distribute_static_tls),
};
#undef SLOT

interpos_func_t *
__libc_interposing_slot(int interposno)
{
	return (&__libc_interposing[interposno]);
}

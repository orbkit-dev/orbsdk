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
/*
 * Two slots the runtime linker drives, and on this console there is no runtime linker driving them.
 * Both replace a FreeBSD libc function (lib/libc/gen/elf_utils.c) that libthr would otherwise
 * override; here the caller itself is absent, so the correct body is empty rather than a thunk into
 * libkernel. Each is cast to interpos_func_t, so a narrower signature than the slot's is harmless:
 * an unused argument in a register costs nothing on amd64, and neither is ever called.
 */

/* rtld calls this when it loads an object that asks for an executable stack. Upstream reads
   KERN_USRSTACK by sysctl and mprotects the main stack to _rtld_get_stack_prot(). Nothing here can
   happen: libkernel answers no sysctl, orbis_rtld.c's _rtld_get_stack_prot() returns PROT_READ |
   PROT_WRITE with no PROT_EXEC by design, and Sony's loader is not rtld and never asks. A program
   that wants executable memory takes it from orbis_jit.c instead. */
static void map_stacks_exec(void) {}

/* rtld calls this when a newly loaded object is given a STATIC TLS offset, to copy its TLS
   initialisation image into the block each existing thread already has. ⚠ A LOADABLE MODULE HERE
   HAS NO STATIC TLS TO DISTRIBUTE. Since ORB-62 a .prx is linked -shared -Bsymbolic, so its
   thread-locals are general-dynamic - reached through __tls_get_addr with DTPMOD64/DTPOFF64
   relocations the loader fills - and never placed in the executable's static TLS block. That is the
   whole point of decision-24: a module's thread-locals are the loader's. Doing nothing is therefore
   not a gap but the correct answer, and it would stop being correct only if a module were linked
   back into local-exec, which is the defect ORB-62 fixed. */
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

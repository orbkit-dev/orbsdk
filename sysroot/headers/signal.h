/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The kernel's signal numbers, sigprocmask `how` values and sigaction flags. The SDK's headers carry
 * Linux's; the kernel is FreeBSD's. Every value here is ORBIS_ABI_* in abi/orbis_abi.h and was
 * measured on hardware. See doc-8, ORB-34.
 *
 * This fixes code compiled against the sysroot only. libc.a members compiled with Linux's values
 * keep them (signal, __block_all_sigs, sigaddset, ...): ORB-34.
 */
#ifndef _ORBSDK_SIGNAL_H
#define _ORBSDK_SIGNAL_H

#include_next <signal.h>

#undef SIGBUS
#undef SIGUSR1
#undef SIGUSR2
#undef SIGCHLD
#undef SIGCONT
#undef SIGSTOP
#undef SIGTSTP
#undef SIGURG
#undef SIGIO
#undef SIGPOLL
#undef SIGSYS
#undef SIGUNUSED
#undef SIGSTKFLT /* Linux only */
#undef SIGPWR    /* Linux only */
#define SIGEMT    7
#define SIGBUS    10
#define SIGSYS    12
#define SIGURG    16
#define SIGSTOP   17
#define SIGTSTP   18
#define SIGCONT   19
#define SIGCHLD   20
#define SIGIO     23
#define SIGINFO   29
#define SIGUSR1   30
#define SIGUSR2   31
#define SIGTHR    32
#define SIGLIBRT  33

/* FreeBSD's realtime range. Constants, not musl's __libc_current_sigrtmin(), which answers 35. */
#undef SIGRTMIN
#undef SIGRTMAX
#define SIGRTMIN  65
#define SIGRTMAX  126

/* One past the highest signal, so an array indexed by signal number holds SIGRTMAX. */
#undef _NSIG
#undef NSIG
#define _NSIG     129
#define NSIG      _NSIG

#undef SIG_BLOCK
#undef SIG_UNBLOCK
#undef SIG_SETMASK
#define SIG_BLOCK   1
#define SIG_UNBLOCK 2
#define SIG_SETMASK 3

#undef SA_ONSTACK
#undef SA_RESTART
#undef SA_RESETHAND
#undef SA_NOCLDSTOP
#undef SA_NODEFER
#undef SA_NOCLDWAIT
#undef SA_SIGINFO
#undef SA_ONESHOT
#undef SA_NOMASK
#undef SA_RESTORER /* Linux only */
#define SA_ONSTACK   0x0001
#define SA_RESTART   0x0002
#define SA_RESETHAND 0x0004
#define SA_NOCLDSTOP 0x0008
#define SA_NODEFER   0x0010
#define SA_NOCLDWAIT 0x0020
#define SA_SIGINFO   0x0040
#define SA_ONESHOT   SA_RESETHAND
#define SA_NOMASK    SA_NODEFER

#undef SS_DISABLE
#define SS_DISABLE 0x0004

#endif /* _ORBSDK_SIGNAL_H */

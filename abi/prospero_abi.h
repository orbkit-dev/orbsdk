/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * What the PlayStation 5's kernel and libkernel write, return and accept, as something the compiler checks.
 * Every number is measured by tests/prospero-abi on firmware 13.60, 2026-12-29; none is copied from
 * orbis_abi.h. doc-34 has the method, and what differs from the PlayStation 4. scripts/build-sysroot.sh compiles
 * this file with PROSPERO_ABI_CHECK_HEADERS, so a header that drifts fails the build.
 */
#ifndef PROSPERO_ABI_H
#define PROSPERO_ABI_H

#include <stddef.h>

#ifndef __PROSPERO__
#error "prospero_abi.h describes the PlayStation 5 and is meaningless elsewhere"
#endif

/* struct stat, 120 bytes. Read back for a file, a directory and /app0/eboot.bin. */
enum {
  PROSPERO_ABI_STAT_SIZEOF = 120,
  PROSPERO_ABI_STAT_DEV = 0,
  PROSPERO_ABI_STAT_INO = 4,
  PROSPERO_ABI_STAT_MODE = 8,
  PROSPERO_ABI_STAT_NLINK = 10,
  PROSPERO_ABI_STAT_UID = 12,
  PROSPERO_ABI_STAT_ATIM = 0x18,
  PROSPERO_ABI_STAT_MTIM = 0x28,
  PROSPERO_ABI_STAT_CTIM = 0x38,
  PROSPERO_ABI_STAT_SIZE = 0x48,
  PROSPERO_ABI_STAT_BLOCKS = 0x50,
  PROSPERO_ABI_STAT_BLKSIZE = 0x58,
  PROSPERO_ABI_STAT_BIRTHTIM = 0x68,
  PROSPERO_ABI_MODE_T_SIZEOF = 2,
};

/* struct dirent, as getdirentries writes it. */
enum {
  PROSPERO_ABI_DIRENT_FILENO = 0,
  PROSPERO_ABI_INO_T_SIZEOF = 4,
  PROSPERO_ABI_DIRENT_RECLEN = 4,
  PROSPERO_ABI_DIRENT_TYPE = 6,
  PROSPERO_ABI_DIRENT_NAMLEN = 7,
  PROSPERO_ABI_DIRENT_NAME = 8,
  PROSPERO_ABI_DT_DIR = 4,
  PROSPERO_ABI_DT_REG = 8,
};

/* struct kevent: two events are 32 bytes apart. */
enum {
  PROSPERO_ABI_KEVENT_SIZEOF = 32,
  PROSPERO_ABI_KEVENT_IDENT = 0,
  PROSPERO_ABI_KEVENT_FILTER = 8,
  PROSPERO_ABI_KEVENT_FLAGS = 10,
  PROSPERO_ABI_KEVENT_DATA = 16,
  PROSPERO_ABI_KEVENT_UDATA = 0x18,
  PROSPERO_ABI_EVFILT_TIMER = -7,
};

/* time and rusage. Clocks 0 and 4 advance with the wall, 1 and 2 with the processor's time. */
enum {
  PROSPERO_ABI_TIMESPEC_SIZEOF = 16,
  PROSPERO_ABI_TIMEVAL_SIZEOF = 16,
  PROSPERO_ABI_RUSAGE_SIZEOF = 144,
  PROSPERO_ABI_RUSAGE_STIME = 16,
  PROSPERO_ABI_RUSAGE_MAXRSS = 32,
  PROSPERO_ABI_CLOCK_REALTIME = 0,
  PROSPERO_ABI_CLOCK_VIRTUAL = 1,
  PROSPERO_ABI_CLOCK_PROF = 2,
  PROSPERO_ABI_CLOCK_MONOTONIC = 4,
};

/* pollfd, iovec and sockets. */
enum {
  PROSPERO_ABI_POLLFD_SIZEOF = 8,
  PROSPERO_ABI_POLLFD_REVENTS = 6,
  PROSPERO_ABI_POLLIN = 1,
  PROSPERO_ABI_POLLOUT = 4,
  PROSPERO_ABI_IOVEC_SIZEOF = 16,
  PROSPERO_ABI_IOVEC_LEN = 8,
  PROSPERO_ABI_SOCKADDR_FAMILY = 1,
  PROSPERO_ABI_SOCKADDR_IN_SIZEOF = 16,
  PROSPERO_ABI_SOCKADDR_IN_PORT = 2,
  PROSPERO_ABI_SOCKADDR_IN_ADDR = 4,
  PROSPERO_ABI_AF_INET = 2,
  PROSPERO_ABI_SOL_SOCKET = 0xffff,
  PROSPERO_ABI_SO_REUSEADDR = 4,
};

/* signals: the structures. */
enum {
  PROSPERO_ABI_SIGACTION_SIZEOF = 32,
  PROSPERO_ABI_SIGACTION_FLAGS = 8,
  PROSPERO_ABI_SIGACTION_MASK = 12,
  PROSPERO_ABI_SIGSET_SIZEOF = 16,
  PROSPERO_ABI_STACK_T_SIZE = 8,
  PROSPERO_ABI_STACK_T_FLAGS = 16,
  PROSPERO_ABI_SIGINFO_CODE = 8,
  PROSPERO_ABI_SIGINFO_ADDR = 0x18,
};

/* signals: the numbers. */
enum {
  PROSPERO_ABI_SIG_BLOCK = 1,
  PROSPERO_ABI_SIG_UNBLOCK = 2,
  PROSPERO_ABI_SIG_SETMASK = 3,
  PROSPERO_ABI_SA_ONSTACK = 1,
  PROSPERO_ABI_SA_SIGINFO = 0x40,
  PROSPERO_ABI_SS_DISABLE = 4,
  PROSPERO_ABI_SIGBUS = 10,
  PROSPERO_ABI_SIGSEGV = 11,
  PROSPERO_ABI_SIGSYS = 12,
  PROSPERO_ABI_SIGSTOP = 17,
};

/* errno, each one provoked. */
enum {
  PROSPERO_ABI_ENOENT = 2,
  PROSPERO_ABI_EBADF = 9,
  PROSPERO_ABI_EDEADLK = 11,
  PROSPERO_ABI_EBUSY = 16,
  PROSPERO_ABI_EEXIST = 17,
  PROSPERO_ABI_ENOTDIR = 20,
  PROSPERO_ABI_EISDIR = 21,
  PROSPERO_ABI_EINVAL = 22,
  PROSPERO_ABI_ESPIPE = 29,
  PROSPERO_ABI_EPIPE = 32,
  PROSPERO_ABI_EAGAIN = 35,
  PROSPERO_ABI_ENOTSOCK = 38,
  PROSPERO_ABI_EAFNOSUPPORT = 47,
  PROSPERO_ABI_ENOTCONN = 57,
  PROSPERO_ABI_ETIMEDOUT = 60,
  PROSPERO_ABI_ECONNREFUSED = 61,
  PROSPERO_ABI_ENAMETOOLONG = 63,
  PROSPERO_ABI_ENOTEMPTY = 66,
};

/* open and mmap flags, by what they do. */
enum {
  PROSPERO_ABI_O_APPEND = 8,
  PROSPERO_ABI_O_NONBLOCK = 4,
  PROSPERO_ABI_O_CREAT = 0x200,
  PROSPERO_ABI_O_TRUNC = 0x400,
  PROSPERO_ABI_O_EXCL = 0x800,
  PROSPERO_ABI_O_DIRECTORY = 0x20000,
  PROSPERO_ABI_MAP_PRIVATE_ANON = 0x1002,
  PROSPERO_ABI_PAGE_SIZE = 0x4000,
};

/* threads: what each init writes, and the smallest stack. */
enum {
  PROSPERO_ABI_MUTEX_SIZEOF = 8,
  PROSPERO_ABI_COND_SIZEOF = 8,
  PROSPERO_ABI_RWLOCK_SIZEOF = 8,
  PROSPERO_ABI_ATTR_SIZEOF = 8,
  PROSPERO_ABI_MUTEXATTR_SIZEOF = 8,
  PROSPERO_ABI_CONDATTR_SIZEOF = 8,
  PROSPERO_ABI_RWLOCKATTR_SIZEOF = 8,
  PROSPERO_ABI_BARRIER_SIZEOF = 8,
  PROSPERO_ABI_BARRIERATTR_SIZEOF = 8,
  PROSPERO_ABI_SPINLOCK_SIZEOF = 8,
  PROSPERO_ABI_KEY_SIZEOF = 4,
  PROSPERO_ABI_SEM_SIZEOF = 16,
  PROSPERO_ABI_STACK_MIN = 0x4000,
};

/* Where the machine context starts in a signal handler's third argument. */
enum {
  PROSPERO_ABI_UC_MCONTEXT = 0x40,
};

#ifdef PROSPERO_ABI_CHECK_HEADERS
#include <sys/types.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <sys/event.h>
#include <sys/mman.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/ucontext.h>
#include <sys/uio.h>
#include <time.h>

#define PROSPERO_ABI_SAME(name, header) \
  _Static_assert((long long)(header) == PROSPERO_ABI_##name, #header " is not the console's PROSPERO_ABI_" #name)

PROSPERO_ABI_SAME(STAT_SIZEOF, sizeof(struct stat));
PROSPERO_ABI_SAME(STAT_DEV, offsetof(struct stat, st_dev));
PROSPERO_ABI_SAME(STAT_INO, offsetof(struct stat, st_ino));
PROSPERO_ABI_SAME(STAT_MODE, offsetof(struct stat, st_mode));
PROSPERO_ABI_SAME(STAT_NLINK, offsetof(struct stat, st_nlink));
PROSPERO_ABI_SAME(STAT_UID, offsetof(struct stat, st_uid));
PROSPERO_ABI_SAME(STAT_ATIM, offsetof(struct stat, st_atim));
PROSPERO_ABI_SAME(STAT_MTIM, offsetof(struct stat, st_mtim));
PROSPERO_ABI_SAME(STAT_CTIM, offsetof(struct stat, st_ctim));
PROSPERO_ABI_SAME(STAT_SIZE, offsetof(struct stat, st_size));
PROSPERO_ABI_SAME(STAT_BLOCKS, offsetof(struct stat, st_blocks));
PROSPERO_ABI_SAME(STAT_BLKSIZE, offsetof(struct stat, st_blksize));
PROSPERO_ABI_SAME(STAT_BIRTHTIM, offsetof(struct stat, st_birthtim));
PROSPERO_ABI_SAME(MODE_T_SIZEOF, sizeof(mode_t));

PROSPERO_ABI_SAME(DIRENT_FILENO, offsetof(struct dirent, d_fileno));
PROSPERO_ABI_SAME(INO_T_SIZEOF, sizeof(ino_t));
PROSPERO_ABI_SAME(DIRENT_RECLEN, offsetof(struct dirent, d_reclen));
PROSPERO_ABI_SAME(DIRENT_TYPE, offsetof(struct dirent, d_type));
PROSPERO_ABI_SAME(DIRENT_NAMLEN, offsetof(struct dirent, d_namlen));
PROSPERO_ABI_SAME(DIRENT_NAME, offsetof(struct dirent, d_name));
PROSPERO_ABI_SAME(DT_DIR, DT_DIR);
PROSPERO_ABI_SAME(DT_REG, DT_REG);

PROSPERO_ABI_SAME(KEVENT_SIZEOF, sizeof(struct kevent));
PROSPERO_ABI_SAME(KEVENT_IDENT, offsetof(struct kevent, ident));
PROSPERO_ABI_SAME(KEVENT_FILTER, offsetof(struct kevent, filter));
PROSPERO_ABI_SAME(KEVENT_FLAGS, offsetof(struct kevent, flags));
PROSPERO_ABI_SAME(KEVENT_DATA, offsetof(struct kevent, data));
PROSPERO_ABI_SAME(KEVENT_UDATA, offsetof(struct kevent, udata));
PROSPERO_ABI_SAME(EVFILT_TIMER, EVFILT_TIMER);

PROSPERO_ABI_SAME(TIMESPEC_SIZEOF, sizeof(struct timespec));
PROSPERO_ABI_SAME(TIMEVAL_SIZEOF, sizeof(struct timeval));
PROSPERO_ABI_SAME(RUSAGE_SIZEOF, sizeof(struct rusage));
PROSPERO_ABI_SAME(RUSAGE_STIME, offsetof(struct rusage, ru_stime));
PROSPERO_ABI_SAME(RUSAGE_MAXRSS, offsetof(struct rusage, ru_maxrss));
PROSPERO_ABI_SAME(CLOCK_REALTIME, CLOCK_REALTIME);
PROSPERO_ABI_SAME(CLOCK_VIRTUAL, CLOCK_VIRTUAL);
PROSPERO_ABI_SAME(CLOCK_PROF, CLOCK_PROF);
PROSPERO_ABI_SAME(CLOCK_MONOTONIC, CLOCK_MONOTONIC);

PROSPERO_ABI_SAME(POLLFD_SIZEOF, sizeof(struct pollfd));
PROSPERO_ABI_SAME(POLLFD_REVENTS, offsetof(struct pollfd, revents));
PROSPERO_ABI_SAME(POLLIN, POLLIN);
PROSPERO_ABI_SAME(POLLOUT, POLLOUT);
PROSPERO_ABI_SAME(IOVEC_SIZEOF, sizeof(struct iovec));
PROSPERO_ABI_SAME(IOVEC_LEN, offsetof(struct iovec, iov_len));
PROSPERO_ABI_SAME(SOCKADDR_FAMILY, offsetof(struct sockaddr, sa_family));
PROSPERO_ABI_SAME(SOCKADDR_IN_SIZEOF, sizeof(struct sockaddr_in));
PROSPERO_ABI_SAME(SOCKADDR_IN_PORT, offsetof(struct sockaddr_in, sin_port));
PROSPERO_ABI_SAME(SOCKADDR_IN_ADDR, offsetof(struct sockaddr_in, sin_addr));
PROSPERO_ABI_SAME(AF_INET, AF_INET);
PROSPERO_ABI_SAME(SOL_SOCKET, SOL_SOCKET);
PROSPERO_ABI_SAME(SO_REUSEADDR, SO_REUSEADDR);

PROSPERO_ABI_SAME(SIGACTION_SIZEOF, sizeof(struct sigaction));
PROSPERO_ABI_SAME(SIGACTION_FLAGS, offsetof(struct sigaction, sa_flags));
PROSPERO_ABI_SAME(SIGACTION_MASK, offsetof(struct sigaction, sa_mask));
PROSPERO_ABI_SAME(SIGSET_SIZEOF, sizeof(sigset_t));
PROSPERO_ABI_SAME(STACK_T_SIZE, offsetof(stack_t, ss_size));
PROSPERO_ABI_SAME(STACK_T_FLAGS, offsetof(stack_t, ss_flags));
PROSPERO_ABI_SAME(SIGINFO_CODE, offsetof(siginfo_t, si_code));
PROSPERO_ABI_SAME(SIGINFO_ADDR, offsetof(siginfo_t, si_addr));

PROSPERO_ABI_SAME(SIG_BLOCK, SIG_BLOCK);
PROSPERO_ABI_SAME(SIG_UNBLOCK, SIG_UNBLOCK);
PROSPERO_ABI_SAME(SIG_SETMASK, SIG_SETMASK);
PROSPERO_ABI_SAME(SA_ONSTACK, SA_ONSTACK);
PROSPERO_ABI_SAME(SA_SIGINFO, SA_SIGINFO);
PROSPERO_ABI_SAME(SS_DISABLE, SS_DISABLE);
PROSPERO_ABI_SAME(SIGBUS, SIGBUS);
PROSPERO_ABI_SAME(SIGSEGV, SIGSEGV);
PROSPERO_ABI_SAME(SIGSYS, SIGSYS);
PROSPERO_ABI_SAME(SIGSTOP, SIGSTOP);

PROSPERO_ABI_SAME(ENOENT, ENOENT);
PROSPERO_ABI_SAME(EBADF, EBADF);
PROSPERO_ABI_SAME(EDEADLK, EDEADLK);
PROSPERO_ABI_SAME(EBUSY, EBUSY);
PROSPERO_ABI_SAME(EEXIST, EEXIST);
PROSPERO_ABI_SAME(ENOTDIR, ENOTDIR);
PROSPERO_ABI_SAME(EISDIR, EISDIR);
PROSPERO_ABI_SAME(EINVAL, EINVAL);
PROSPERO_ABI_SAME(ESPIPE, ESPIPE);
PROSPERO_ABI_SAME(EPIPE, EPIPE);
PROSPERO_ABI_SAME(EAGAIN, EAGAIN);
PROSPERO_ABI_SAME(ENOTSOCK, ENOTSOCK);
PROSPERO_ABI_SAME(EAFNOSUPPORT, EAFNOSUPPORT);
PROSPERO_ABI_SAME(ENOTCONN, ENOTCONN);
PROSPERO_ABI_SAME(ETIMEDOUT, ETIMEDOUT);
PROSPERO_ABI_SAME(ECONNREFUSED, ECONNREFUSED);
PROSPERO_ABI_SAME(ENAMETOOLONG, ENAMETOOLONG);
PROSPERO_ABI_SAME(ENOTEMPTY, ENOTEMPTY);

PROSPERO_ABI_SAME(O_APPEND, O_APPEND);
PROSPERO_ABI_SAME(O_NONBLOCK, O_NONBLOCK);
PROSPERO_ABI_SAME(O_CREAT, O_CREAT);
PROSPERO_ABI_SAME(O_TRUNC, O_TRUNC);
PROSPERO_ABI_SAME(O_EXCL, O_EXCL);
PROSPERO_ABI_SAME(O_DIRECTORY, O_DIRECTORY);
PROSPERO_ABI_SAME(MAP_PRIVATE_ANON, (MAP_PRIVATE | MAP_ANON));
PROSPERO_ABI_SAME(PAGE_SIZE, PAGE_SIZE);

PROSPERO_ABI_SAME(MUTEX_SIZEOF, sizeof(pthread_mutex_t));
PROSPERO_ABI_SAME(COND_SIZEOF, sizeof(pthread_cond_t));
PROSPERO_ABI_SAME(RWLOCK_SIZEOF, sizeof(pthread_rwlock_t));
PROSPERO_ABI_SAME(ATTR_SIZEOF, sizeof(pthread_attr_t));
PROSPERO_ABI_SAME(MUTEXATTR_SIZEOF, sizeof(pthread_mutexattr_t));
PROSPERO_ABI_SAME(CONDATTR_SIZEOF, sizeof(pthread_condattr_t));
PROSPERO_ABI_SAME(RWLOCKATTR_SIZEOF, sizeof(pthread_rwlockattr_t));
PROSPERO_ABI_SAME(BARRIER_SIZEOF, sizeof(pthread_barrier_t));
PROSPERO_ABI_SAME(BARRIERATTR_SIZEOF, sizeof(pthread_barrierattr_t));
PROSPERO_ABI_SAME(SPINLOCK_SIZEOF, sizeof(pthread_spinlock_t));
PROSPERO_ABI_SAME(KEY_SIZEOF, sizeof(pthread_key_t));
PROSPERO_ABI_SAME(SEM_SIZEOF, sizeof(sem_t));
PROSPERO_ABI_SAME(STACK_MIN, PTHREAD_STACK_MIN);

/* The one disagreement: FreeBSD 11's ucontext_t has the machine context at 0x10. When this fails because the header
 * was corrected, assert the equality in its place. orb-misc.8, doc-34. */
_Static_assert(offsetof(ucontext_t, uc_mcontext) + 0x30 == PROSPERO_ABI_UC_MCONTEXT,
               "the header's uc_mcontext moved against PROSPERO_ABI_UC_MCONTEXT");
#endif /* PROSPERO_ABI_CHECK_HEADERS */

#endif /* PROSPERO_ABI_H */

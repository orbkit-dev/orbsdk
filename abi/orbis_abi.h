/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The ABI truth table: what the PlayStation 4 kernel and libkernel actually do, stated as something
 * the compiler checks. Compiled by every build. A header that drifts fails the build rather than a
 * user. See ORB-3, decision-3.
 *
 * Every statement carries its SOURCE OF AUTHORITY, because the C library underneath this is going to
 * be replaced (decision-4) and a fact borrowed from the current one does not survive that. The
 * question "does this die with musl?" must be answerable by reading one word, not by remembering.
 *
 *   [KERNEL]    the kernel or libkernel writes it, returns it, or refuses without it. Survives any
 *               libc, any toolchain, any triple. This is the only tier that is permanent.
 *   [SONY]      Sony's own headers or a Sony library's interface. Survives a libc change.
 *   [LIBC]      what the C library currently underneath us claims. ⚠ DIES WITH musl. Recorded so it
 *               can be found and deleted, never so it can be relied on.
 *   [HEADER]    what the headers in the include path claim right now. Asserted so a change breaks
 *               the build; expected to be deleted when the sysroot replaces them.
 *
 * Where the two agree, there is one assertion. Where they disagree — which is the whole reason the
 * predecessor overlay existed — the disagreement itself is asserted, with a message saying to delete
 * the block when it stops being true. An assertion that silently starts passing for the wrong reason
 * is worse than no assertion.
 *
 * Every number below carries the date it was measured and where. Nothing here is inferred from a
 * header that was already suspected of lying.
 */
#ifndef ORBIS_ABI_H
#define ORBIS_ABI_H

#include <stddef.h>

#if !defined(__ORBIS__) && !defined(__PS4__)
#error "orbis_abi.h describes the PlayStation 4 target and is meaningless elsewhere"
#endif

/* ------------------------------------------------------------------ [KERNEL] struct stat
 *
 * The kernel is FreeBSD 9, before the 64-bit inode change that reshaped stat and dirent in FreeBSD
 * 12.0. One typedef explains every field offset difference against the musl headers the SDK ships:
 * mode_t is 16 bits here and 32 there.
 *
 * Offsets measured on the console by writing a known file and reading the raw buffer libkernel
 * fills; recorded in the predecessor tree at src/orbis_stat.cpp:30-41.
 */
enum {
  ORBIS_ABI_STAT_DEV    = 0x00, /* uint32 */
  ORBIS_ABI_STAT_INO    = 0x04, /* uint32 */
  ORBIS_ABI_STAT_MODE   = 0x08, /* uint16 — 16-bit mode_t, the whole defect */
  ORBIS_ABI_STAT_NLINK  = 0x0a, /* uint16 */
  ORBIS_ABI_STAT_UID    = 0x0c, /* uint32 */
  ORBIS_ABI_STAT_GID    = 0x10, /* uint32 */
  ORBIS_ABI_STAT_RDEV   = 0x14, /* uint32 */
  ORBIS_ABI_STAT_ATIM   = 0x18, /* timespec { int64 sec, int64 nsec } */
  ORBIS_ABI_STAT_MTIM   = 0x28,
  ORBIS_ABI_STAT_CTIM   = 0x38,
  ORBIS_ABI_STAT_SIZE   = 0x48, /* int64 */
  ORBIS_ABI_STAT_BLOCKS = 0x50  /* int64 */
};

/* [KERNEL] What the kernel writes into those fields on /data, measured from the raw buffer on
 * 2026-09-21 (tests/g1-smoke, pre-filled with 0xAA so an unwritten byte would show):
 *
 *     st_mode   correct for a file and for two directories
 *     st_atim   a plausible timestamp
 *     st_dev    0      st_ino   0      st_nlink   0      for every file and directory measured
 *
 * The first two pin the layout: the sixteen bytes between 0x08 and 0x18 fit only FreeBSD 9's order,
 * so st_nlink is at 0x0a as the table says. The zeros are the filesystem's, not a layout error, and
 * they mean (st_dev, st_ino) cannot identify a file — std::filesystem::equivalent answers true for
 * any two. doc-5 has the consequences. Measured on /data only; other mounts are unmeasured. */
enum {
  ORBIS_ABI_DATA_ST_DEV   = 0,
  ORBIS_ABI_DATA_ST_INO   = 0,
  ORBIS_ABI_DATA_ST_NLINK = 0
};

/* ------------------------------------------------------------------ [KERNEL] struct dirent
 *
 * The other struct the FreeBSD 12 inode change reshaped, and the reason the header pin has two sides
 * rather than one (decision-3). The kernel writes these records into our buffer directly:
 * `getdents` and `getdirentries` are libkernel's in runtime/libc/sys/syscalls.tab, so every field
 * below is a layout the kernel chose and the header must agree with.
 *
 * FreeBSD 11, measured from the sysroot 2026-09-23 with orbis-clang:
 *
 *     d_fileno  0, 4 bytes      ino_t is 32-bit here; FreeBSD 12 makes it 64-bit
 *     d_reclen  4, 2 bytes
 *     d_type    6, 1 byte
 *     d_namlen  7, 1 byte       FreeBSD 12 widens this to 16 bits and adds two pad fields
 *     d_name    8, 256 bytes
 *     sizeof            264
 *
 * ⚠ THE ASSERTION IS ABOUT THE PIN, NOT ABOUT A RAW BUFFER. Every other entry in this file that says
 * [KERNEL] was measured by reading back what libkernel wrote; this one is the header's own shape,
 * checked so that a header from a later FreeBSD cannot arrive unnoticed. What makes it worth having
 * anyway is that a wrong answer here is silent: a FreeBSD 12 layout over FreeBSD 11 records reads
 * d_name from offset 24 and every entry comes back as an empty or garbage name, with no error
 * anywhere. The kernel side is unmeasured and ORB-75 says so; tests/g1-smoke's `raw dirent` line is
 * where it will land.
 */
enum {
  ORBIS_ABI_DIRENT_FILENO      = 0,
  ORBIS_ABI_DIRENT_FILENO_SIZE = 4,
  ORBIS_ABI_DIRENT_RECLEN      = 4,
  ORBIS_ABI_DIRENT_TYPE        = 6,
  ORBIS_ABI_DIRENT_NAMLEN      = 7,
  ORBIS_ABI_DIRENT_NAMLEN_SIZE = 1,
  ORBIS_ABI_DIRENT_NAME        = 8,
  ORBIS_ABI_DIRENT_SIZE        = 264
};

/* ------------------------------------------------------------------ [SONY] memory
 *
 * The alignment Sony's sample allocator uses for direct memory, as both length round-up and
 * alignment. A convention, not a kernel limit: the kernel accepts 16 KiB (ORBIS_ABI_DIRECT_GRANULE).
 */
enum {
  ORBIS_ABI_DIRECT_ALIGN = 0x200000 /* 2 MiB */
};

/* [KERNEL] PROT_READ|PROT_WRITE and MAP_PRIVATE|MAP_ANON as the FreeBSD kernel numbers them, not as
 * Linux does. The values are the kernel's and survive; what does not survive is the observation
 * that musl's allocator emits exactly this tuple (`movl $3,%edx; movl $0x1002,%ecx` at malloc+0x70
 * and __expand_heap+0x5c), which is why the interposer could claim only these two. A different libc
 * will emit different tuples and that is not a defect. */
enum {
  ORBIS_ABI_PROT_RW          = 3,
  ORBIS_ABI_MAP_PRIVATE_ANON = 0x1002
};

/* ------------------------------------------------------------------ [KERNEL] the page
 *
 * 16 KiB, enforced by the kernel: mprotect on a 4 KiB range protects the whole 16 KiB page around
 * it. Measured 2026-09-21; rc 0 from mprotect on a sub-page range is not evidence of small pages.
 * See doc-8. */
enum {
  ORBIS_ABI_PAGE_SIZE = 0x4000
};
/* The granule direct memory enforces. Allocation length and alignment, map length and physical offset
 * must be multiples of it; 4 KiB is refused with EINVAL. Measured 2026-09-21, doc-8. */
enum {
  ORBIS_ABI_DIRECT_GRANULE = 0x4000
};
_Static_assert(ORBIS_ABI_DIRECT_GRANULE == ORBIS_ABI_PAGE_SIZE, "direct memory no longer works in pages");
_Static_assert(ORBIS_ABI_DIRECT_ALIGN % ORBIS_ABI_PAGE_SIZE == 0,
               "direct-memory alignment no longer covers the page");

/* ------------------------------------------------------------------ [LOADER] static TLS
 *
 * Where the loader puts an executable's static TLS block: at the thread pointer minus the TLS
 * segment's size rounded up to 32 bytes. lld's local-exec code rounds to PT_TLS's own p_align, so
 * orbis.ld aligns .tdata to 32 and the two agree (ORB-57, doc-19).
 *
 * Measured 2026-09-22 on firmware 11.00, at PT_TLS size 0x98: the loader's block (the first module's
 * entry in the DTV at %fs:8) sat at tp-0xa0, which is round(0x98, 32) and not round(0x98, 16) + 16.
 * With p_align 8 the same program read jemalloc's thread state 0x18 bytes off and crashed in
 * pthread_mutex_lock. tests/libc/hello checks the two against each other before it allocates. */
enum {
  ORBIS_ABI_TLS_OFFSET_ALIGN = 32
};
_Static_assert(ORBIS_ABI_TLS_OFFSET_ALIGN >= 16 &&
               (ORBIS_ABI_TLS_OFFSET_ALIGN & (ORBIS_ABI_TLS_OFFSET_ALIGN - 1)) == 0,
               "a TLS offset alignment that is not a power of two at least 16 cannot be an ELF p_align");

/* ------------------------------------------------------------------ [KERNEL] errno
 *
 * The console returns FreeBSD's ETIMEDOUT, 60. The prebuilt libc++ 11 in the SDK was compiled
 * against Linux headers and compares against 110 — `cmpl $0x6e, -0x6c(%rbp)` in
 * condition_variable::__do_timed_wait — so every timed wait that actually timed out threw instead
 * of returning. Anything built in this tree already sees 60 through the headers; only the prebuilt
 * archive expects 110. */
enum { ORBIS_ABI_ETIMEDOUT = 60 };

/* ------------------------------------------------------------------ [KERNEL] clock ids
 *
 * The SDK ships the Linux clock-id table while clock_gettime is libkernel's entry into a
 * FreeBSD-derived kernel:
 *
 *     id   OpenOrbis <time.h>          FreeBSD kernel
 *     0    CLOCK_REALTIME              CLOCK_REALTIME
 *     1    CLOCK_MONOTONIC             CLOCK_VIRTUAL     <- process USER cpu time
 *     2    CLOCK_PROCESS_CPUTIME_ID    CLOCK_PROF
 *     4    CLOCK_MONOTONIC_RAW         CLOCK_MONOTONIC
 *
 * libc++ asks for CLOCK_MONOTONIC, writes 1, and is answered with CPU time. Measured on the console
 * 2026-08-06: sceKernelGetProcessTime 20000 us against steady_clock 2993 us — 14.96%. Not a slow
 * clock but a different quantity: the loop spent ~85% of its wall time in the kernel, where
 * CLOCK_VIRTUAL does not advance. Confirmed independently by host-side UDP log timestamps.
 *
 * Re-measured 2026-09-21 against sceKernelGetProcessTimeCounter: over 150 ms spin + 150 ms sleep,
 * ids 0 and 4 advance 300 ms, ids 1 and 2 advance 150. id 4 is the monotonic clock. See doc-8.
 */
enum {
  ORBIS_ABI_CLOCKID_REALTIME = 0,
  ORBIS_ABI_CLOCKID_VIRTUAL  = 1,
  ORBIS_ABI_CLOCKID_PROF      = 2,
  ORBIS_ABI_CLOCKID_MONOTONIC = 4
};

/* ------------------------------------------------------------------ [KERNEL] threads
 *
 * These are scePthread's, not musl's — OpenOrbis's musl has 85 zero-byte files under
 * src/thread/ps4/ and an 8-byte empty libpthread.a, because threads were handed to libkernel
 * wholesale. So they survive the libc change (decision-9).
 *
 * Measured on the console 2026-08-19, all four calls returning 0:
 *
 *     a freshly pthread_attr_init'd attr claims      65536 B
 *     the MAIN thread, created by the loader       2097152 B
 *     a thread created with attr = NULL              65536 B
 *     a thread created with a default-init attr      65536 B
 *     PTHREAD_STACK_MIN                                2048 B   <- the SDK header's; the kernel refuses it
 *
 * The main thread gets exactly FreeBSD's THR_STACK_DEFAULT for 64-bit. So the platform knows a sane
 * number and applies it to the first thread, then hands every other thread a thirty-second of it.
 * A fresh attr reports the default, so "asked for 65536" and "asked for nothing" are
 * indistinguishable — which is why the policy raises both.
 */
enum {
  ORBIS_ABI_STACK_DEFAULT = 65536,
  ORBIS_ABI_STACK_MAIN    = 2097152,
  ORBIS_ABI_STACK_MIN     = 16384 /* first size setstacksize accepts, 2026-09-21; doc-8 */
};
_Static_assert(ORBIS_ABI_STACK_MIN == ORBIS_ABI_PAGE_SIZE, "the stack minimum no longer equals the page");
_Static_assert(ORBIS_ABI_STACK_MAIN == 2 * 1024 * 1024,
               "the main thread no longer gets FreeBSD's THR_STACK_DEFAULT — re-measure the policy");

/* ------------------------------------------------------------------ [KERNEL] signals
 *
 * FreeBSD's values, from the FreeBSD 9 headers, not Linux's. The SDK ships Linux's.
 */
enum {
  ORBIS_ABI_SS_ONSTACK = 0x0001,
  ORBIS_ABI_SS_DISABLE = 0x0004, /* Linux says 2 */
  ORBIS_ABI_SA_ONSTACK = 0x0001, /* Linux says 0x08000000 */
  ORBIS_ABI_SA_SIGINFO = 0x0040  /* Linux says 4; at Linux's value handlers lose siginfo */
};

/* sigprocmask's `how`, FreeBSD's. Measured 2026-09-21 through libc.a's sigprocmask and libkernel's
 * pthread_sigmask: 0 is refused with EINVAL, 1 blocks, 2 unblocks. The SDK's header says Linux's
 * 0/1/2, so SIG_BLOCK fails and SIG_SETMASK unblocks. See doc-8. */
enum {
  ORBIS_ABI_SIG_BLOCK   = 1,
  ORBIS_ABI_SIG_UNBLOCK = 2,
  ORBIS_ABI_SIG_SETMASK = 3
};

/* stack_t is a LAYOUT question, not a size one — both orders are 24 bytes, which is why the defect
 * was silent. FreeBSD orders it { ss_sp, ss_size, ss_flags }; Linux and therefore the SDK order it
 * { ss_sp, ss_flags, ss_size }. sigaltstack is libkernel's and reads FreeBSD's. */
enum {
  ORBIS_ABI_STACK_T_SIZE     = 24,
  ORBIS_ABI_STACK_T_SS_SP    = 0,
  ORBIS_ABI_STACK_T_SS_SIZE  = 8,
  ORBIS_ABI_STACK_T_SS_FLAGS = 16
};

/* ------------------------------------------------------------------ [KERNEL] signal numbers
 *
 * FreeBSD's numbering; the SDK's <bits/signal.h> carries Linux's. Measured 2026-09-21: sigaction
 * refuses 9 and 17 and accepts 19, and the kernel's crash report names signal 12 SIGSYS. Numbers
 * not listed here (1-6, 8, 9, 11, 13-15, 26, 27) are the same in both. See doc-8. */
enum {
  ORBIS_ABI_SIGEMT    = 7,
  ORBIS_ABI_SIGBUS    = 10,
  ORBIS_ABI_SIGSYS    = 12, /* measured: the crash report */
  ORBIS_ABI_SIGURG    = 16,
  ORBIS_ABI_SIGSTOP   = 17, /* measured: sigaction refuses it */
  ORBIS_ABI_SIGTSTP   = 18,
  ORBIS_ABI_SIGCONT   = 19, /* measured: sigaction accepts it */
  ORBIS_ABI_SIGCHLD   = 20,
  ORBIS_ABI_SIGTTIN   = 21,
  ORBIS_ABI_SIGTTOU   = 22,
  ORBIS_ABI_SIGIO     = 23,
  ORBIS_ABI_SIGXCPU   = 24,
  ORBIS_ABI_SIGXFSZ   = 25,
  ORBIS_ABI_SIGWINCH  = 28,
  ORBIS_ABI_SIGINFO   = 29,
  ORBIS_ABI_SIGUSR1   = 30,
  ORBIS_ABI_SIGUSR2   = 31
};

/* ------------------------------------------------------------------ [KERNEL] structs libkernel writes
 *
 * Measured 2026-09-21 by reading back what libkernel wrote into a filled buffer (ORB-9, doc-8).
 *
 * kevent's stride is the console's, not the header's: a kevent wait that returned two events wrote
 * 64 bytes of a 160-byte buffer and put the second event at offset 32, with filter, flags, data and
 * udata all reading correctly at the offsets below (tests/g1-smoke, `s.kevent`). FreeBSD 12 would
 * have written 128. */
enum {
  ORBIS_ABI_SIGACTION_SIZE     = 32,
  ORBIS_ABI_SIGACTION_FLAGS    = 8,
  ORBIS_ABI_SIGACTION_MASK     = 12,
  ORBIS_ABI_SIGSET_SIZE        = 16,
  ORBIS_ABI_RUSAGE_SIZE        = 144,
  ORBIS_ABI_RUSAGE_STIME       = 16,
  ORBIS_ABI_RUSAGE_MAXRSS      = 32,
  ORBIS_ABI_TIMEVAL_SIZE       = 16,
  ORBIS_ABI_TIMESPEC_SIZE      = 16,
  ORBIS_ABI_KEVENT_SIZE        = 32, /* FreeBSD 11; 12 grew it to 64. Layout below */
  ORBIS_ABI_KEVENT_IDENT       = 0,  /* uintptr */
  ORBIS_ABI_KEVENT_FILTER      = 8,  /* int16 */
  ORBIS_ABI_KEVENT_FLAGS       = 10, /* uint16 */
  ORBIS_ABI_KEVENT_FFLAGS      = 12, /* uint32 */
  ORBIS_ABI_KEVENT_DATA        = 16, /* intptr */
  ORBIS_ABI_KEVENT_UDATA       = 24, /* void * */
  ORBIS_ABI_POLLFD_SIZE        = 8,
  ORBIS_ABI_POLLFD_REVENTS     = 6,
  ORBIS_ABI_IOVEC_SIZE         = 16,
  ORBIS_ABI_IOVEC_LEN          = 8,
  ORBIS_ABI_SOCKADDR_FAMILY    = 1  /* byte 0 is sa_len */
};

/* ------------------------------------------------------------------ [KERNEL] the signal frame
 *
 * What a handler gets as its third argument. Measured 2026-12-29 by tests/ucontext, which reads and changes registers
 * through the header; the PlayStation 5 has the same. FreeBSD 11 has uc_mcontext at 0x10 (doc-34, orb-misc.8). */
enum {
  ORBIS_ABI_UC_MCONTEXT     = 0x40,
  ORBIS_ABI_UC_RIP          = 0xe0,
  ORBIS_ABI_UC_FPSTATE      = 0x140,
  ORBIS_ABI_MCONTEXT_SIZE   = 0x480, /* the kernel's mc_len */
  ORBIS_ABI_UCONTEXT_SIZE   = 0x500  /* the siginfo_t follows */
};

/* ------------------------------------------------------------------ [KERNEL] syscalls
 *
 * _umtx_op is syscall 454 and answers ENOSYS when issued directly. libkernel exports a working
 * _umtx_op at 0xd366, and ktimer_create at 0xd730.
 *
 * ⚠ Preferring libkernel's _umtx_op is NOT the default, on evidence: an A/B on the Vulkan CTS gave
 * 49/49 with a 64-bucket pthread implementation against 15 tests aborted with libkernel's. The
 * mechanism behind that is not established and the measurement stands until ORB-35 repeats it.
 * libkernel's _umtx_op itself works as a compare-and-wait (doc-8).
 */
enum { ORBIS_ABI_SYS_UMTX_OP = 454 };

/* ------------------------------------------------------------------ [HEADER] the include path as it stands today
 *
 * Below this line the assertions are about the headers currently in the include path, not about the
 * console. They are transitional by construction: each one is expected to be deleted when the
 * sysroot replaces the SDK's headers (decision-1, decision-3).
 */
#ifdef ORBIS_ABI_CHECK_HEADERS
/* sys/types.h first: FreeBSD's <sys/event.h> spells its fields u_short and u_int and includes
   nothing that defines them, as it does upstream. */
#include <sys/types.h>
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <sys/event.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/ucontext.h>
#include <sys/uio.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <time.h>
#include <wchar.h>
#include <orbis/_types/ime_dialog.h>

/* Sony's IME Dialog is UTF-16: the SDK's header compiled with its own 16-bit wchar_t
 * (x86_64-scei-ps4) puts OrbisImeKeycode's fields at 0, 2, 4, 8, 12, 16, 24 in 32 bytes. Under a
 * 32-bit wchar_t, character is 4 bytes and every field after it moves. ORB-48. */
_Static_assert(sizeof(((OrbisImeKeycode *)0)->character) == 2, "OrbisImeKeycode.character is not UTF-16");
_Static_assert(offsetof(OrbisImeKeycode, status) == 4 && offsetof(OrbisImeKeycode, type) == 8
               && offsetof(OrbisImeKeycode, userId) == 12 && offsetof(OrbisImeKeycode, resourceId) == 16
               && offsetof(OrbisImeKeycode, timestamp) == 24 && sizeof(OrbisImeKeycode) == 32,
               "OrbisImeKeycode is not Sony's layout");
_Static_assert(sizeof(*((OrbisImeDialogSetting *)0)->inputTextBuffer) == 2
               && sizeof(*((OrbisImeDialogSetting *)0)->title) == 2, "OrbisImeDialogSetting's text is not UTF-16");

/* The four attribute types musl declared smaller than Sony writes. FreeBSD's are pointers. */
_Static_assert(sizeof(pthread_mutexattr_t)   >= sizeof(void *), "pthread_mutexattr_t undersized");
_Static_assert(sizeof(pthread_condattr_t)    >= sizeof(void *), "pthread_condattr_t undersized");
_Static_assert(sizeof(pthread_barrierattr_t) >= sizeof(void *), "pthread_barrierattr_t undersized");
_Static_assert(sizeof(pthread_spinlock_t)    >= sizeof(void *), "pthread_spinlock_t undersized");

/* libkernel's pthread types are FreeBSD's opaque pointers (decision-9). Until ORB-18 these pinned
 * musl's 40, 48 and 56 bytes, which libkernel accepted only because it reads the first pointer. */
_Static_assert(sizeof(pthread_mutex_t)  == sizeof(void *), "pthread_mutex_t is not libkernel's pointer");
_Static_assert(sizeof(pthread_cond_t)   == sizeof(void *), "pthread_cond_t is not libkernel's pointer");
_Static_assert(sizeof(pthread_rwlock_t) == sizeof(void *), "pthread_rwlock_t is not libkernel's pointer");

/* FreeBSD's { int state; pthread_mutex_t mutex; }. Sony's pthread_once writes one byte into the
 * first word (measured), so the 4 bytes musl gave were enough and these 16 are too. */
_Static_assert(sizeof(pthread_once_t) == 16, "pthread_once_t is not FreeBSD's — re-measure before trusting it");

/* wchar_t is two languages agreeing. The SDK's C headers say `unsigned short`; clang and the
 * prebuilt libc++ say 32 bits, and in C++ the compiler wins whatever a header claims. Failure here
 * means libc.a members are walking two-byte elements over four-byte characters, which surfaced as
 * SIGSEGV in wmemcpy before main(). The width is decision-15's: 32 bits, unconditionally. It was
 * written here as "conditional on gate G2" while G2 was open; G2 closed on C.1 (decision-22) and the
 * condition went with it. */
_Static_assert(sizeof(wchar_t) == 4, "wchar_t is not 32-bit here");

_Static_assert(sizeof(size_t)    == 8, "size_t lost");
_Static_assert(sizeof(pthread_t) == 8, "pthread_t lost");

/* THE AGREEMENT. Until ORB-18 this asserted the SDK's Linux order (ss_flags at 8), which the overlay
 * swapped into the kernel's. FreeBSD's header is the kernel's. */
_Static_assert(sizeof(stack_t) == ORBIS_ABI_STACK_T_SIZE, "stack_t is no longer 24 bytes");
_Static_assert(offsetof(stack_t, ss_flags) == ORBIS_ABI_STACK_T_SS_FLAGS, "stack_t is not the kernel's");

/* The signal constants the headers hand out must be FreeBSD's, because they cross into libkernel. */
_Static_assert(SS_ONSTACK == ORBIS_ABI_SS_ONSTACK, "SS_ONSTACK is not FreeBSD's");
_Static_assert(SS_DISABLE == ORBIS_ABI_SS_DISABLE, "SS_DISABLE is Linux's 2 again");
_Static_assert(SA_ONSTACK == ORBIS_ABI_SA_ONSTACK, "SA_ONSTACK is Linux's 0x08000000 again");
_Static_assert(SA_SIGINFO == ORBIS_ABI_SA_SIGINFO, "SA_SIGINFO is Linux's 4 again — handlers lose siginfo");

/* THE AGREEMENT. Until 2026-09-21 this block asserted the opposite — that the header placed
 * st_size somewhere other than 0x48 — with a message saying to delete it the day the headers became
 * correct. A corrected musl header made them correct, and since ORB-18 FreeBSD's header is the
 * kernel's own. Every field the kernel writes is where the header reads it. */
_Static_assert(sizeof(mode_t) == 2, "mode_t is not the kernel's 16 bits");
_Static_assert(offsetof(struct stat, st_mode)   == ORBIS_ABI_STAT_MODE,   "st_mode moved");
_Static_assert(offsetof(struct stat, st_nlink)  == ORBIS_ABI_STAT_NLINK,  "st_nlink moved");
_Static_assert(offsetof(struct stat, st_uid)    == ORBIS_ABI_STAT_UID,    "st_uid moved");
_Static_assert(offsetof(struct stat, st_atim)   == ORBIS_ABI_STAT_ATIM,   "st_atim moved");
_Static_assert(offsetof(struct stat, st_size)   == ORBIS_ABI_STAT_SIZE,   "st_size moved");
_Static_assert(offsetof(struct stat, st_blocks) == ORBIS_ABI_STAT_BLOCKS, "st_blocks moved");

/* THE OTHER HALF OF THE PIN. struct stat above is checked field by field; struct dirent was not
 * checked at all until ORB-75, although decision-3's own reasoning names both as what the FreeBSD 12
 * inode change reshaped. A FreeBSD 12 dirent over FreeBSD 11 records is silent: d_name would be read
 * from 24 instead of 8 and every directory would appear to hold entries with empty names. */
_Static_assert(sizeof(ino_t) == ORBIS_ABI_DIRENT_FILENO_SIZE,
               "ino_t is 64-bit — these are FreeBSD 12 headers and the kernel is not FreeBSD 12 (decision-3)");
_Static_assert(sizeof(struct dirent) == ORBIS_ABI_DIRENT_SIZE, "struct dirent is not FreeBSD 11's 264 bytes");
_Static_assert(offsetof(struct dirent, d_fileno) == ORBIS_ABI_DIRENT_FILENO, "d_fileno moved");
_Static_assert(sizeof(((struct dirent *)0)->d_fileno) == ORBIS_ABI_DIRENT_FILENO_SIZE, "d_fileno widened");
_Static_assert(offsetof(struct dirent, d_reclen) == ORBIS_ABI_DIRENT_RECLEN, "d_reclen moved");
_Static_assert(offsetof(struct dirent, d_type)   == ORBIS_ABI_DIRENT_TYPE,   "d_type moved");
_Static_assert(offsetof(struct dirent, d_namlen) == ORBIS_ABI_DIRENT_NAMLEN, "d_namlen moved");
_Static_assert(sizeof(((struct dirent *)0)->d_namlen) == ORBIS_ABI_DIRENT_NAMLEN_SIZE,
               "d_namlen widened — FreeBSD 12 makes it 16-bit and pads around it");
_Static_assert(offsetof(struct dirent, d_name)   == ORBIS_ABI_DIRENT_NAME,
               "d_name moved — every directory entry would come back with the wrong name and no error");

/* kevent. The size was a constant here with nothing checking it, and its own comment named the
 * hazard: FreeBSD 12 grew the struct to 64 bytes. The console writes 32 (`s.kevent`). */
_Static_assert(sizeof(struct kevent) == ORBIS_ABI_KEVENT_SIZE,
               "struct kevent is not the 32 bytes the kernel writes");
_Static_assert(offsetof(struct kevent, ident)  == ORBIS_ABI_KEVENT_IDENT,  "kevent ident moved");
_Static_assert(offsetof(struct kevent, filter) == ORBIS_ABI_KEVENT_FILTER, "kevent filter moved");
_Static_assert(offsetof(struct kevent, flags)  == ORBIS_ABI_KEVENT_FLAGS,  "kevent flags moved");
_Static_assert(offsetof(struct kevent, fflags) == ORBIS_ABI_KEVENT_FFLAGS, "kevent fflags moved");
_Static_assert(offsetof(struct kevent, data)   == ORBIS_ABI_KEVENT_DATA,   "kevent data moved");
_Static_assert(offsetof(struct kevent, udata)  == ORBIS_ABI_KEVENT_UDATA,  "kevent udata moved");

/* Structs libkernel writes, where the header agrees. */
_Static_assert(sizeof(struct sigaction) == ORBIS_ABI_SIGACTION_SIZE, "sigaction size");
_Static_assert(offsetof(struct sigaction, sa_flags) == ORBIS_ABI_SIGACTION_FLAGS, "sa_flags moved");
_Static_assert(offsetof(struct sigaction, sa_mask) == ORBIS_ABI_SIGACTION_MASK, "sa_mask moved");
_Static_assert(sizeof(sigset_t) == ORBIS_ABI_SIGSET_SIZE, "sigset_t size");
_Static_assert(sizeof(struct timeval) == ORBIS_ABI_TIMEVAL_SIZE, "timeval size");
_Static_assert(sizeof(struct timespec) == ORBIS_ABI_TIMESPEC_SIZE, "timespec size");
_Static_assert(sizeof(struct pollfd) == ORBIS_ABI_POLLFD_SIZE, "pollfd size");
_Static_assert(offsetof(struct pollfd, revents) == ORBIS_ABI_POLLFD_REVENTS, "revents moved");
_Static_assert(sizeof(struct iovec) == ORBIS_ABI_IOVEC_SIZE, "iovec size");
_Static_assert(offsetof(struct iovec, iov_len) == ORBIS_ABI_IOVEC_LEN, "iov_len moved");
_Static_assert(offsetof(struct sockaddr, sa_family) == ORBIS_ABI_SOCKADDR_FAMILY, "sa_family moved");
_Static_assert(offsetof(struct rusage, ru_stime) == ORBIS_ABI_RUSAGE_STIME, "ru_stime moved");
_Static_assert(offsetof(struct rusage, ru_maxrss) == ORBIS_ABI_RUSAGE_MAXRSS, "ru_maxrss moved");

/* sysroot/patches/freebsd/0006 (orb-misc.8). */
_Static_assert(offsetof(ucontext_t, uc_mcontext) == ORBIS_ABI_UC_MCONTEXT, "uc_mcontext is not where the kernel writes it");
_Static_assert(offsetof(ucontext_t, uc_mcontext.mc_rip) == ORBIS_ABI_UC_RIP, "mc_rip moved");
_Static_assert(offsetof(ucontext_t, uc_mcontext.mc_fpstate) == ORBIS_ABI_UC_FPSTATE, "mc_fpstate moved");
_Static_assert(sizeof(mcontext_t) == ORBIS_ABI_MCONTEXT_SIZE, "mcontext_t is not the kernel's size");
_Static_assert(sizeof(ucontext_t) == ORBIS_ABI_UCONTEXT_SIZE, "ucontext_t is not the kernel's size");

/* Until ORB-18 musl's rusage was larger than what the kernel writes; FreeBSD's is the kernel's. */
_Static_assert(sizeof(struct rusage) == ORBIS_ABI_RUSAGE_SIZE, "rusage is not the kernel's size");

/* THE AGREEMENT. Until ORB-34 these asserted the opposite: the SDK's header gave Linux's signal
 * numbers, sigprocmask values and flags (doc-8). Since ORB-18 FreeBSD's signal.h gives the kernel's. */
_Static_assert(SIGBUS  == ORBIS_ABI_SIGBUS,  "SIGBUS is not the kernel's");
_Static_assert(SIGSYS  == ORBIS_ABI_SIGSYS,  "SIGSYS is not the kernel's");
_Static_assert(SIGURG  == ORBIS_ABI_SIGURG,  "SIGURG is not the kernel's");
_Static_assert(SIGSTOP == ORBIS_ABI_SIGSTOP, "SIGSTOP is not the kernel's");
_Static_assert(SIGTSTP == ORBIS_ABI_SIGTSTP, "SIGTSTP is not the kernel's");
_Static_assert(SIGCONT == ORBIS_ABI_SIGCONT, "SIGCONT is not the kernel's");
_Static_assert(SIGCHLD == ORBIS_ABI_SIGCHLD, "SIGCHLD is not the kernel's");
_Static_assert(SIGTTIN == ORBIS_ABI_SIGTTIN, "SIGTTIN is not the kernel's");
_Static_assert(SIGTTOU == ORBIS_ABI_SIGTTOU, "SIGTTOU is not the kernel's");
_Static_assert(SIGIO   == ORBIS_ABI_SIGIO,   "SIGIO is not the kernel's");
_Static_assert(SIGXCPU == ORBIS_ABI_SIGXCPU, "SIGXCPU is not the kernel's");
_Static_assert(SIGXFSZ == ORBIS_ABI_SIGXFSZ, "SIGXFSZ is not the kernel's");
_Static_assert(SIGWINCH == ORBIS_ABI_SIGWINCH, "SIGWINCH is not the kernel's");
_Static_assert(SIGUSR1 == ORBIS_ABI_SIGUSR1, "SIGUSR1 is not the kernel's");
_Static_assert(SIGUSR2 == ORBIS_ABI_SIGUSR2, "SIGUSR2 is not the kernel's");
_Static_assert(SIG_BLOCK   == ORBIS_ABI_SIG_BLOCK,   "SIG_BLOCK is not the kernel's");
_Static_assert(SIG_UNBLOCK == ORBIS_ABI_SIG_UNBLOCK, "SIG_UNBLOCK is not the kernel's");
_Static_assert(SIG_SETMASK == ORBIS_ABI_SIG_SETMASK, "SIG_SETMASK is not the kernel's");
_Static_assert(SA_ONSTACK == ORBIS_ABI_SA_ONSTACK && SA_SIGINFO == ORBIS_ABI_SA_SIGINFO, "SA_* are not the kernel's");
/* FreeBSD's NSIG is 32 and counts only the old signals; _SIG_MAXSIG covers the realtime range. */
_Static_assert(SIGRTMIN == 65 && SIGRTMAX == 126 && _SIG_MAXSIG > SIGRTMAX, "the realtime range is not FreeBSD's");

/* sysroot/patches/freebsd/0002 (ORB-44); FreeBSD's 2048 is refused with EINVAL (doc-8). */
_Static_assert(PTHREAD_STACK_MIN == ORBIS_ABI_STACK_MIN, "PTHREAD_STACK_MIN is not the kernel's minimum stack");

/* sysroot/patches/freebsd/0001 (ORB-31); amd64's header says 4 KiB. */
_Static_assert(PAGE_SIZE == ORBIS_ABI_PAGE_SIZE, "PAGE_SIZE is not the kernel's 16 KiB page");

/* sysroot/patches/freebsd/0003 (ORB-47); FreeBSD has no ENODATA, and 9919 is libc++'s own value. */
_Static_assert(ENODATA == 9919, "ENODATA is not the value libc++ falls back to");

/* The constant whose mismatch already cost this project once: the prebuilt libc++ 11 compared a timed
 * wait against Linux's 110 and threw on every wait that timed out. The console answers 60
 * (tests/g1-smoke, `s.umtx`: rc -1 errno 60 after 150.8 ms). Nothing asserted it until ORB-75. */
_Static_assert(ETIMEDOUT == ORBIS_ABI_ETIMEDOUT, "ETIMEDOUT is Linux's 110 again — every timed wait throws");

/* mmap's two tuples, as the kernel numbers them. Measured on the console: prot 3 with flags 0x1002
 * returns a writable mapping, and Linux's 0x22 returns 0x80020009 (tests/g1-smoke, `m.mmap`). */
_Static_assert((PROT_READ | PROT_WRITE) == ORBIS_ABI_PROT_RW, "PROT_READ|PROT_WRITE is not the kernel's 3");
_Static_assert((MAP_PRIVATE | MAP_ANON) == ORBIS_ABI_MAP_PRIVATE_ANON,
               "MAP_PRIVATE|MAP_ANON is Linux's 0x22 again — mmap answers 0x80020009");

/* The clock ids, where the header's names and the kernel's quantities disagree by design. id 1 is
 * CLOCK_VIRTUAL on this kernel, so a header that calls it CLOCK_MONOTONIC hands libc++ CPU time; what
 * must hold is that CLOCK_MONOTONIC names 4. Measured 2026-09-21 and again on every smoke run
 * (`m.clock`: over 150 ms spin plus 150 ms sleep, ids 0 and 4 advance 300 ms, ids 1 and 2 advance 150). */
_Static_assert(CLOCK_REALTIME  == ORBIS_ABI_CLOCKID_REALTIME,  "CLOCK_REALTIME is not the kernel's 0");
_Static_assert(CLOCK_MONOTONIC == ORBIS_ABI_CLOCKID_MONOTONIC,
               "CLOCK_MONOTONIC is not the kernel's 4 — steady_clock would measure CPU time");

/* decision-15: the triple predefines __FreeBSD__ 11, matching the 11.4 header pin (decision-3). */
_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15's x86_64-unknown-freebsd11");
#endif /* ORBIS_ABI_CHECK_HEADERS */

#endif /* ORBIS_ABI_H */

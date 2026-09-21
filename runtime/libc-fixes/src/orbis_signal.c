/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Replacements for the libc.a members that compiled Linux's signal values in (ORB-34, doc-8).
 * Linked in the --whole-archive span, so these definitions win and the libc.a members that hold the
 * originals are never extracted. Each one defines every global symbol its libc.a member defines,
 * so no half-replaced member can be pulled in for a leftover symbol. Removed when the libc goes
 * (ORB-18).
 *
 * Everything goes to libkernel under an orbsdk_raw_ name with the kernel's values spelled out, so
 * the file means the same thing whichever <signal.h> it is compiled against.
 */
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define K_SIG_BLOCK   1
#define K_SIG_SETMASK 3
#define K_SA_RESTART  0x0002
#define K_MAXSIG      128 /* FreeBSD's _SIG_MAXSIG */

typedef struct { uint32_t bits[4]; } kset; /* FreeBSD sigset_t, 16 bytes */
typedef struct {
  void (*handler)(int);
  int flags;
  kset mask;
} kaction; /* FreeBSD struct sigaction, 32 bytes */

int orbsdk_raw_sigaction(int sig, const kaction *act, kaction *oact) __asm__("_sigaction");
int orbsdk_raw_sigprocmask(int how, const kset *set, kset *oset) __asm__("_sigprocmask");

_Static_assert(sizeof(kset) == 16, "sigset_t is not the kernel's 16 bytes");
_Static_assert(sizeof(kaction) == 32 && offsetof(kaction, mask) == 12, "sigaction is not the kernel's");

/* --- signal.lo: signal, bsd_signal, __sysv_signal ------------------------------------------------
 * BSD semantics, as musl's: the handler stays installed and interrupted calls restart. musl compiled
 * Linux's SA_RESTART 0x10000000 in, which this kernel ignores. */
typedef void (*sighandler)(int);

sighandler signal(int sig, sighandler h) {
  kaction sa = {h, K_SA_RESTART, {{0}}}, old;
  if (orbsdk_raw_sigaction(sig, &sa, &old) < 0) return (sighandler)-1; /* SIG_ERR */
  return old.handler;
}
sighandler bsd_signal(int sig, sighandler h) __attribute__((alias("signal")));
sighandler __sysv_signal(int sig, sighandler h) __attribute__((alias("signal")));

/* --- siginterrupt.lo ----------------------------------------------------------------------------- */
int siginterrupt(int sig, int flag) {
  kaction sa;
  if (orbsdk_raw_sigaction(sig, NULL, &sa) < 0) return -1;
  if (flag) sa.flags &= ~K_SA_RESTART;
  else sa.flags |= K_SA_RESTART;
  return orbsdk_raw_sigaction(sig, &sa, NULL);
}

/* --- block.lo: __block_all_sigs, __block_app_sigs, __restore_sigs ---------------------------------
 * musl passed Linux's `how` (0 = BLOCK, 2 = SETMASK). The kernel refuses 0 and reads 2 as UNBLOCK,
 * so the block did nothing and the restore unblocked. "App" signals exclude the implementation's
 * own: FreeBSD's SIGTHR (32) and SIGLIBRT (33). */
static const kset all_mask = {{0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu}};
static const kset app_mask = {{0x7fffffffu, 0xfffffffeu, 0xffffffffu, 0xffffffffu}}; /* bit 31 = 32, bit 32 = 33 */

void __block_all_sigs(void *set) { orbsdk_raw_sigprocmask(K_SIG_BLOCK, &all_mask, (kset *)set); }
void __block_app_sigs(void *set) { orbsdk_raw_sigprocmask(K_SIG_BLOCK, &app_mask, (kset *)set); }
void __restore_sigs(void *set) { orbsdk_raw_sigprocmask(K_SIG_SETMASK, (const kset *)set, NULL); }

/* --- sigaddset.lo, sigdelset.lo, sigismember.lo, sigfillset.lo ------------------------------------
 * musl refused anything above 64 and its own 32-34; the kernel's signals run to 128, with the
 * realtime range at 65-126. */
static int bad(int sig) { return sig < 1 || sig > K_MAXSIG; }

int sigaddset(void *set, int sig) {
  if (bad(sig)) { errno = EINVAL; return -1; }
  ((kset *)set)->bits[(sig - 1) / 32] |= 1u << ((sig - 1) % 32);
  return 0;
}
int sigdelset(void *set, int sig) {
  if (bad(sig)) { errno = EINVAL; return -1; }
  ((kset *)set)->bits[(sig - 1) / 32] &= ~(1u << ((sig - 1) % 32));
  return 0;
}
int sigismember(const void *set, int sig) {
  if (bad(sig)) return 0;
  return (((const kset *)set)->bits[(sig - 1) / 32] >> ((sig - 1) % 32)) & 1;
}
int sigfillset(void *set) {
  memcpy(set, &all_mask, sizeof all_mask);
  return 0;
}

/* --- sigrtmin.lo, sigrtmax.lo -------------------------------------------------------------------- */
int __libc_current_sigrtmin(void) { return 65; }
int __libc_current_sigrtmax(void) { return 126; }

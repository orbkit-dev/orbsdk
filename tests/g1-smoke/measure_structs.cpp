/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * ORB-9 and ORB-33: the layouts of the structs that cross into libkernel, read back from what
 * libkernel writes. Every call goes to libkernel's own symbol through an orbsdk_raw_ name, with a
 * raw buffer in FreeBSD 11's layout, so no header in the include path takes part. Each line prints
 * the bytes the kernel wrote beside what the headers in the include path claim. See doc-8.
 */
#include <cerrno>
#include <cstdarg>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <netinet/in.h>
#include <unistd.h>

extern "C" {
/* libkernel's entry points. libc.a defines none of these names - verified 2026-09-23 (ORB-64) with
   llvm-nm over the sysroot's libc.a and against runtime/libc/sys/syscalls.tab, which marks every one
   of them `libkernel`. The underscore spellings below are libkernel's own, taken directly so this
   file measures the kernel's structs and not an interposer's view of them. */
int     orbsdk_raw_sigaction(int sig, const void* act, void* oact) __asm__("_sigaction");
int     orbsdk_raw_sigprocmask(int how, const void* set, void* oset) __asm__("_sigprocmask");
int     orbsdk_raw_sigaltstack(const void* ss, void* old) __asm__("sigaltstack");
int     orbsdk_raw_getrusage(int who, void* ru) __asm__("getrusage");
int     orbsdk_raw_kqueue(void) __asm__("kqueue");
int     orbsdk_raw_kevent(int kq, const void* chg, int nchg, void* ev, int nev, const void* ts) __asm__("kevent");
int     orbsdk_raw_pipe(int fds[2]) __asm__("pipe");
ssize_t orbsdk_raw_readv(int fd, const void* iov, int n) __asm__("readv");
int     orbsdk_raw_poll(void* fds, unsigned n, int timeout) __asm__("poll");
int     orbsdk_raw_bind(int s, const void* addr, uint32_t len) __asm__("bind");
int     orbsdk_raw_getsockname(int s, void* addr, uint32_t* len) __asm__("getsockname");
int     orbsdk_raw_umtx_op(void* obj, int op, unsigned long val, void* uaddr, void* uaddr2) __asm__("_umtx_op");
int     orbsdk_raw_kill(int pid, int sig) __asm__("kill");
int     orbsdk_raw_getpid(void) __asm__("getpid");
int     orbsdk_raw_fcntl(int fd, int cmd, long arg) __asm__("_fcntl");
/* The raw entry. The `open` a program links is liborbis-compat's orbis_paths.o, which anchors a
   relative path and passes FreeBSD flags through; this probe wants neither. */
int32_t sceKernelOpen(const char* path, int flags, int mode);
int     orbsdk_raw_ftruncate(int fd, int64_t len) __asm__("ftruncate");
int32_t sceKernelMmap(void* addr, size_t len, int prot, int flags, int fd, int64_t off, void** res);
int32_t sceKernelGettimeofday(void* tv);
int32_t sceKernelAllocateDirectMemory(int64_t start, int64_t end, size_t len, size_t align, int32_t type, int64_t* phys);
int32_t sceKernelMapDirectMemory(void** addr, size_t len, int32_t prot, int32_t flags, int64_t phys, size_t align);
int32_t sceKernelReleaseDirectMemory(int64_t phys, size_t len);
size_t  sceKernelGetDirectMemorySize(void);
int32_t sceKernelMunmap(void* addr, size_t len);
int32_t sceKernelClockGettime(int32_t id, void* ts);
uint64_t sceKernelGetProcessTimeCounter(void);
uint64_t sceKernelGetProcessTimeCounterFrequency(void);
int32_t sceKernelUsleep(uint32_t usec);
}

namespace {

void say(const char* fmt, ...) {
  char buf[640];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  if (n < 0) return;
  if (n > (int)sizeof(buf) - 1) n = sizeof(buf) - 1;
  buf[n] = '\n';
  (void)!write(1, buf, (size_t)n + 1);
}

constexpr unsigned char FILL = 0xAA;

/* How many leading bytes of a FILL-filled buffer the kernel changed: the offset one past the last
 * byte that is no longer FILL. A written byte that happens to equal FILL reads as untouched, so
 * this is a lower bound, which is why every probe also prints the fields themselves. */
size_t written(const unsigned char* b, size_t n) {
  size_t w = 0;
  for (size_t i = 0; i < n; ++i)
    if (b[i] != FILL) w = i + 1;
  return w;
}

void hex(const char* tag, const unsigned char* b, size_t n) {
  char line[400];
  size_t o = 0;
  for (size_t i = 0; i < n && o + 4 < sizeof(line); ++i)
    o += (size_t)snprintf(line + o, sizeof(line) - o, "%02x%s", b[i], (i % 8 == 7) ? "  " : " ");
  say("%s %s", tag, line);
}

template <class T> T at(const unsigned char* b, size_t off) {
  T v;
  memcpy(&v, b + off, sizeof v);
  return v;
}

double ms_since(uint64_t c0) {
  return double(sceKernelGetProcessTimeCounter() - c0) * 1000.0 /
         double(sceKernelGetProcessTimeCounterFrequency());
}

/* --- sigaction and sigset_t ---------------------------------------------------------------------
 * FreeBSD 11: struct sigaction { handler @0 (8), int sa_flags @8, sigset_t sa_mask @12 (16) },
 * sizeof 32 with padding. sigset_t is four uint32 words, signal n at bit (n-1). */
volatile int g_usr2_hits;
void on_usr2(int) { g_usr2_hits = g_usr2_hits + 1; }

void probe_sigaction() {
  alignas(16) unsigned char act[64];
  memset(act, 0, sizeof act);
  void (*h)(int) = on_usr2;
  memcpy(act, &h, 8);
  int32_t flags = 0x40; /* SA_SIGINFO, a value the readback can recognise */
  memcpy(act + 8, &flags, 4);
  uint32_t mask0 = 1u << (SIGUSR1 - 1);
  memcpy(act + 12, &mask0, 4);
  int r1 = orbsdk_raw_sigaction(SIGUSR2, act, nullptr);

  alignas(16) unsigned char old[64];
  memset(old, FILL, sizeof old);
  int r2 = orbsdk_raw_sigaction(SIGUSR2, nullptr, old);
  say("s.sigaction set rc %d, get rc %d, kernel wrote %zu of 64 bytes; flags@8 %#x mask@12 %#x %#x %#x %#x handler@0 %s",
      r1, r2, written(old, sizeof old), at<uint32_t>(old, 8), at<uint32_t>(old, 12), at<uint32_t>(old, 16),
      at<uint32_t>(old, 20), at<uint32_t>(old, 24), at<void*>(old, 0) == (void*)h ? "ours" : "NOT ours");
  hex("s.sigaction bytes", old, 40);
  say("s.sigaction header: sizeof %zu, sa_flags @%zu, sa_mask @%zu, sizeof(sigset_t) %zu   <- FreeBSD 11: 32, 8, 12, 16",
      sizeof(struct sigaction), offsetof(struct sigaction, sa_flags), offsetof(struct sigaction, sa_mask),
      sizeof(sigset_t));

  /* restore default before anything raises SIGUSR2 */
  memset(act, 0, sizeof act);
  orbsdk_raw_sigaction(SIGUSR2, act, nullptr);

  alignas(16) unsigned char set[128], oset[128];
  memset(set, 0, sizeof set);
  uint32_t w0 = 1u << (SIGUSR2 - 1);
  memcpy(set, &w0, 4);
  int b = orbsdk_raw_sigprocmask(1 /* SIG_BLOCK */, set, nullptr);
  memset(oset, FILL, sizeof oset);
  int q = orbsdk_raw_sigprocmask(1, nullptr, oset);
  orbsdk_raw_sigprocmask(2 /* SIG_UNBLOCK */, set, nullptr);
  say("s.sigset    block rc %d, query rc %d, kernel wrote %zu of 128 bytes; word0 %#x (want bit %d set)   <- FreeBSD: 16 bytes",
      b, q, written(oset, sizeof oset), at<uint32_t>(oset, 0), SIGUSR2 - 1);
}

/* --- SA_ONSTACK: does the handler run on the alternate stack? ---------------------------------- */
alignas(16) unsigned char g_alt[65536];
volatile uintptr_t g_handler_sp;
void on_usr2_stack(int) {
  volatile char probe;
  g_handler_sp = (uintptr_t)&probe;
}

void probe_sa_onstack() {
  unsigned char ss[24] = {};
  void* sp = g_alt;
  uint64_t sz = sizeof g_alt;
  memcpy(ss, &sp, 8);
  memcpy(ss + 8, &sz, 8); /* flags @16 = 0 */
  int ra = orbsdk_raw_sigaltstack(ss, nullptr);

  unsigned char act[32] = {};
  void (*h)(int) = on_usr2_stack;
  memcpy(act, &h, 8);
  int32_t flags = 0x1; /* SA_ONSTACK, FreeBSD's */
  memcpy(act + 8, &flags, 4);
  int rs = orbsdk_raw_sigaction(SIGUSR2, act, nullptr);
  g_handler_sp = 0;
  int rk = orbsdk_raw_kill(orbsdk_raw_getpid(), SIGUSR2);
  for (int i = 0; i < 100 && !g_handler_sp; ++i) sceKernelUsleep(1000);

  uintptr_t lo = (uintptr_t)g_alt, hi = lo + sizeof g_alt, got = g_handler_sp;
  say("s.onstack   sigaltstack rc %d, sigaction(SA_ONSTACK=0x1) rc %d, kill rc %d; handler sp %#lx, alt stack [%#lx, %#lx): %s",
      ra, rs, rk, (unsigned long)got, (unsigned long)lo, (unsigned long)hi,
      !got ? "handler did NOT run" : (got >= lo && got < hi) ? "ON the alternate stack" : "NOT on the alternate stack");

  memset(act, 0, sizeof act);
  orbsdk_raw_sigaction(SIGUSR2, act, nullptr);
  unsigned char off[24] = {};
  uint32_t dis = 4; /* SS_DISABLE */
  memcpy(off + 16, &dis, 4);
  orbsdk_raw_sigaltstack(off, nullptr);
}

/* --- rusage, timeval, timespec ------------------------------------------------------------------ */
void probe_rusage_and_time() {
  alignas(16) unsigned char ru[256];
  memset(ru, FILL, sizeof ru);
  int r = orbsdk_raw_getrusage(0 /* RUSAGE_SELF */, ru);
  say("s.rusage    rc %d, kernel wrote %zu of 256 bytes; utime %ld.%06ld stime %ld.%06ld maxrss@32 %ld   <- FreeBSD: 144 bytes",
      r, written(ru, sizeof ru), (long)at<int64_t>(ru, 0), (long)at<int64_t>(ru, 8), (long)at<int64_t>(ru, 16),
      (long)at<int64_t>(ru, 24), (long)at<int64_t>(ru, 32));
  hex("s.rusage    u64 words 4..17", ru + 32, 112);
  say("s.rusage    header: sizeof %zu, ru_stime @%zu, ru_maxrss @%zu   <- FreeBSD: 144, 16, 32",
      sizeof(struct rusage), offsetof(struct rusage, ru_stime), offsetof(struct rusage, ru_maxrss));

  alignas(16) unsigned char tv[32];
  memset(tv, FILL, sizeof tv);
  int g = sceKernelGettimeofday(tv);
  say("s.timeval   sceKernelGettimeofday rc %#x, wrote %zu of 32 bytes; sec %ld usec %ld   <- FreeBSD: 16, usec < 1000000",
      (unsigned)g, written(tv, sizeof tv), (long)at<int64_t>(tv, 0), (long)at<int64_t>(tv, 8));

  alignas(16) unsigned char ts[32];
  memset(ts, FILL, sizeof ts);
  int c = sceKernelClockGettime(4, ts);
  say("s.timespec  sceKernelClockGettime(4) rc %#x, wrote %zu of 32 bytes; sec %ld nsec %ld   <- FreeBSD: 16, nsec < 1e9",
      (unsigned)c, written(ts, sizeof ts), (long)at<int64_t>(ts, 0), (long)at<int64_t>(ts, 8));
  say("s.time      header: sizeof(timeval) %zu, sizeof(timespec) %zu", sizeof(struct timeval), sizeof(struct timespec));
}

/* --- kevent ------------------------------------------------------------------------------------
 * FreeBSD 11: { uintptr_t ident @0, short filter @8, u_short flags @10, u_int fflags @12,
 * intptr_t data @16, void* udata @24 }, 32 bytes. FreeBSD 12 appended ext[4], 64 bytes. Two timers
 * registered in one call with a 32-byte stride; the second event's position in the output settles
 * the stride the kernel uses. */
void probe_kevent() {
  int kq = orbsdk_raw_kqueue();
  alignas(16) unsigned char chg[64] = {};
  for (int i = 0; i < 2; ++i) {
    unsigned char* e = chg + 32 * i;
    uint64_t ident = 0x51 + i;
    int16_t filter = -7;           /* EVFILT_TIMER */
    uint16_t flags = 0x1 | 0x10;   /* EV_ADD | EV_ONESHOT */
    int64_t data = 5 + 5 * i;      /* milliseconds */
    uint64_t udata = 0xC0DE0000u + i;
    memcpy(e, &ident, 8);
    memcpy(e + 8, &filter, 2);
    memcpy(e + 10, &flags, 2);
    memcpy(e + 16, &data, 8);
    memcpy(e + 24, &udata, 8);
  }
  int rr = orbsdk_raw_kevent(kq, chg, 2, nullptr, 0, nullptr);
  sceKernelUsleep(50000);
  alignas(16) unsigned char out[160];
  memset(out, FILL, sizeof out);
  int64_t tmo[2] = {0, 200000000};
  int n = orbsdk_raw_kevent(kq, nullptr, 0, out, 2, tmo);
  say("s.kevent    kqueue %d, register rc %d errno %d, wait returned %d, kernel wrote %zu of 160 bytes   <- FreeBSD 11: 2 events, 64 bytes",
      kq, rr, errno, n, written(out, sizeof out));
  for (int i = 0; i < 2; ++i) {
    const unsigned char* e = out + 32 * i;
    say("s.kevent    [%d] @%d: ident %#lx filter %d flags %#x fflags %#x data %ld udata %#lx", i, 32 * i,
        (unsigned long)at<uint64_t>(e, 0), at<int16_t>(e, 8), at<uint16_t>(e, 10), at<uint32_t>(e, 12),
        (long)at<int64_t>(e, 16), (unsigned long)at<uint64_t>(e, 24));
  }
  hex("s.kevent    bytes 64..", out + 64, 32);
  close(kq);
}

/* --- iovec and pollfd, over a pipe --------------------------------------------------------------- */
void probe_iovec_pollfd() {
  int p[2] = {-1, -1};
  int rp = orbsdk_raw_pipe(p);
  (void)!write(p[1], "abcdefgh", 8);

  alignas(16) unsigned char pfd[24];
  memset(pfd, FILL, sizeof pfd);
  int32_t fd0 = p[0], fd1 = p[1];
  int16_t in = 0x1 /* POLLIN */, outv = 0x4 /* POLLOUT */, zero = 0;
  memcpy(pfd, &fd0, 4); memcpy(pfd + 4, &in, 2); memcpy(pfd + 6, &zero, 2);
  memcpy(pfd + 8, &fd1, 4); memcpy(pfd + 12, &outv, 2); memcpy(pfd + 14, &zero, 2);
  int rpoll = orbsdk_raw_poll(pfd, 2, 100);
  say("s.pollfd    pipe rc %d, poll rc %d; [0] revents@6 %#x (want 0x1), [1] revents@14 %#x (want 0x4), bytes 16.. %s   <- 8-byte stride",
      rp, rpoll, at<uint16_t>(pfd, 6), at<uint16_t>(pfd, 14), written(pfd + 16, 8) ? "TOUCHED" : "untouched");

  char a[4] = {}, b[6] = {};
  alignas(16) unsigned char iov[32];
  void* pa = a; void* pb = b;
  uint64_t la = 3, lb = 5;
  memcpy(iov, &pa, 8); memcpy(iov + 8, &la, 8);
  memcpy(iov + 16, &pb, 8); memcpy(iov + 24, &lb, 8);
  ssize_t got = orbsdk_raw_readv(p[0], iov, 2);
  say("s.iovec     readv rc %ld: first \"%s\" second \"%s\"   <- want 8, \"abc\", \"defgh\" (base @0, len @8)",
      (long)got, a, b);
  say("s.io        header: sizeof(iovec) %zu, iov_len @%zu, sizeof(pollfd) %zu, revents @%zu",
      sizeof(struct iovec), offsetof(struct iovec, iov_len), sizeof(struct pollfd), offsetof(struct pollfd, revents));
  close(p[0]);
  close(p[1]);
}

/* --- sockaddr: FreeBSD leads with a length byte, Linux does not -------------------------------- */
void probe_sockaddr() {
  int s = socket(2 /* AF_INET */, 2 /* SOCK_DGRAM */, 0);
  unsigned char linux_sa[16] = {};
  uint16_t fam = 2;
  memcpy(linux_sa, &fam, 2);
  linux_sa[4] = 127; linux_sa[7] = 1;
  int rl = orbsdk_raw_bind(s, linux_sa, 16);
  int el = errno;

  unsigned char bsd_sa[16] = {};
  bsd_sa[0] = 16; bsd_sa[1] = 2;
  bsd_sa[4] = 127; bsd_sa[7] = 1;
  int rb = orbsdk_raw_bind(s, bsd_sa, 16);
  int eb = errno;

  alignas(16) unsigned char out[32];
  memset(out, FILL, sizeof out);
  uint32_t len = sizeof out;
  int rg = orbsdk_raw_getsockname(s, out, &len);
  say("s.sockaddr  socket %d; bind Linux-shaped rc %d errno %d, bind FreeBSD-shaped rc %d errno %d; getsockname rc %d len %u",
      s, rl, el, rb, eb, rg, len);
  hex("s.sockaddr  bytes", out, 20);
  say("s.sockaddr  byte0 (sa_len) %u, byte1 (family) %u, port %u, addr %u.%u.%u.%u   <- FreeBSD: 16, 2, nonzero, 127.0.0.1",
      out[0], out[1], (unsigned)((out[2] << 8) | out[3]), out[4], out[5], out[6], out[7]);
  say("s.sockaddr  header: sizeof(sockaddr) %zu, sa_family @%zu size %zu, sizeof(sockaddr_in) %zu   <- FreeBSD: 16, 1, 1, 16",
      sizeof(struct sockaddr), offsetof(struct sockaddr, sa_family), sizeof(((struct sockaddr*)0)->sa_family),
      sizeof(struct sockaddr_in));
  close(s);
}

/* --- _umtx_op, libkernel's symbol ---------------------------------------------------------------
 * UMTX_OP_WAIT_UINT_PRIVATE 15, UMTX_OP_WAKE_PRIVATE 16. A timeout is (uaddr = sizeof timespec,
 * uaddr2 = relative timespec). */
volatile uint32_t g_word;
volatile int g_waiter_rc = -100;
volatile double g_waiter_ms;

void* umtx_waiter(void*) {
  int64_t ts[2] = {2, 0};
  uint64_t c0 = sceKernelGetProcessTimeCounter();
  g_waiter_rc = orbsdk_raw_umtx_op((void*)&g_word, 15, 0, (void*)(uintptr_t)16, ts);
  g_waiter_ms = ms_since(c0);
  return nullptr;
}

void probe_umtx() {
  g_word = 1;
  int64_t ts[2] = {0, 150000000};
  uint64_t c0 = sceKernelGetProcessTimeCounter();
  int rm = orbsdk_raw_umtx_op((void*)&g_word, 15, 0, (void*)(uintptr_t)16, ts); /* value differs */
  double mm = ms_since(c0);
  g_word = 0;
  c0 = sceKernelGetProcessTimeCounter();
  int rt = orbsdk_raw_umtx_op((void*)&g_word, 15, 0, (void*)(uintptr_t)16, ts); /* value matches */
  int et = errno;
  double mt = ms_since(c0);
  say("s.umtx      mismatch: rc %d after %.1f ms (want at once); match, 150 ms: rc %d errno %d after %.1f ms (want ETIMEDOUT 60)",
      rm, mm, rt, et, mt);

  pthread_t t;
  g_word = 0;
  pthread_create(&t, nullptr, umtx_waiter, nullptr);
  sceKernelUsleep(50000);
  g_word = 1;
  int rw = orbsdk_raw_umtx_op((void*)&g_word, 16, 1, nullptr, nullptr);
  pthread_join(t, nullptr);
  say("s.umtx      wake rc %d; the waiter (2 s deadline) returned rc %d after %.1f ms   <- want 0, about 50 ms",
      rw, g_waiter_rc, g_waiter_ms);
}

/* --- signal NUMBERS, decided by the kernel ------------------------------------------------------
 * The SDK's <bits/signal.h> carries Linux's numbers; the kernel is FreeBSD's. A probe that installs
 * a handler for SIGUSR2 and then kill()s SIGUSR2 agrees with itself whatever the numbering, so each
 * probe here has the kernel pick the number:
 *   - sigaction refuses SIGKILL and SIGSTOP. FreeBSD's SIGSTOP is 17, Linux's is 19.
 *   - O_ASYNC on a pipe makes the kernel send SIGIO. FreeBSD 23, Linux 29.
 *   - touching a file mapping past EOF makes the kernel send SIGBUS. FreeBSD 10, Linux 7. */
volatile int g_sig_seen[129];
void on_any(int s) {
  if (s > 0 && s < 129) g_sig_seen[s] = g_sig_seen[s] + 1;
}

int install(int sig, void (*h)(int)) {
  unsigned char act[32] = {};
  memcpy(act, &h, 8);
  return orbsdk_raw_sigaction(sig, act, nullptr) == 0 ? 0 : errno;
}

void restore(int sig) {
  unsigned char act[32] = {};
  orbsdk_raw_sigaction(sig, act, nullptr);
}

/* --- the `how` of sigprocmask and the flags signal() installs ----------------------------------
 * Linux's SIG_BLOCK/UNBLOCK/SETMASK are 0/1/2; FreeBSD's 1/2/3. libkernel's _sigprocmask took 1 as
 * BLOCK (s.sigset). This asks what the header's values do through the two entry points code uses:
 * libc.a's sigprocmask and libkernel's pthread_sigmask. The mask is read back raw each time.
 * Start mask {SIGALRM}, argument {SIGTERM}. BLOCK gives both, UNBLOCK gives ALRM, SETMASK gives TERM. */
uint32_t raw_mask_word0() {
  alignas(16) unsigned char m[16];
  orbsdk_raw_sigprocmask(1, nullptr, m);
  return at<uint32_t>(m, 0);
}

void raw_set_mask(uint32_t w0) {
  alignas(16) unsigned char m[16] = {};
  memcpy(m, &w0, 4);
  orbsdk_raw_sigprocmask(3 /* FreeBSD SIG_SETMASK */, m, nullptr);
}

const char* verdict(int rc, uint32_t w) {
  const uint32_t alrm = 1u << 13, term = 1u << 14;
  if (rc != 0) return "refused";
  if (w == (alrm | term)) return "BLOCK";
  if (w == alrm) return "UNBLOCK (or nothing)";
  if (w == term) return "SETMASK";
  return "other";
}

void probe_sigmask_how() {
  const uint32_t saved = raw_mask_word0();
  sigset_t arg;
  sigemptyset(&arg);
  sigaddset(&arg, 15);
  const int hows[] = {SIG_BLOCK, SIG_UNBLOCK, SIG_SETMASK};
  const char* names[] = {"SIG_BLOCK", "SIG_UNBLOCK", "SIG_SETMASK"};
  for (int api = 0; api < 2; ++api) {
    char line[320];
    size_t o = 0;
    for (int i = 0; i < 3; ++i) {
      raw_set_mask(1u << 13);
      errno = 0;
      int rc = api == 0 ? sigprocmask(hows[i], &arg, nullptr) : pthread_sigmask(hows[i], &arg, nullptr);
      int e = api == 0 ? errno : rc;
      uint32_t w = raw_mask_word0();
      o += (size_t)snprintf(line + o, sizeof(line) - o, " %s=%d->rc %d err %d mask %#x %s;", names[i], hows[i], rc, e, w,
                            verdict(rc, w));
    }
    say("s.how       %s:%s", api == 0 ? "libc.a sigprocmask" : "pthread_sigmask", line);
  }
  raw_set_mask(saved);
  say("s.how       header: SIG_BLOCK %d SIG_UNBLOCK %d SIG_SETMASK %d   <- FreeBSD: 1 2 3", SIG_BLOCK, SIG_UNBLOCK, SIG_SETMASK);

  signal(14, on_any);
  alignas(16) unsigned char old[32];
  memset(old, FILL, sizeof old);
  orbsdk_raw_sigaction(14, nullptr, old);
  say("s.how       libc.a signal(SIGALRM) installed sa_flags %#x   <- FreeBSD SA_RESTART 0x2, Linux 0x10000000; header SA_RESTART %#x",
      at<uint32_t>(old, 8), (unsigned)SA_RESTART);
  restore(14);
}

void probe_signal_numbers() {
  char line[256];
  size_t o = 0;
  for (int s : {9, 17, 19}) {
    int e = install(s, on_any);
    o += (size_t)snprintf(line + o, sizeof(line) - o, " %d->%s", s, e ? (e == 22 ? "EINVAL" : "err") : "ok");
    if (!e) restore(s);
  }
  say("s.signum    sigaction refuses:%s   <- FreeBSD: 9 and 17 refused, 19 ok. Linux numbering: 9 and 19 refused", line);

  int ia = install(23, on_any), ib = install(29, on_any);
  int p[2] = {-1, -1};
  orbsdk_raw_pipe(p);
  int r1 = orbsdk_raw_fcntl(p[0], 6 /* F_SETOWN */, orbsdk_raw_getpid());
  int e1 = errno;
  int fl = orbsdk_raw_fcntl(p[0], 3 /* F_GETFL */, 0);
  int r2 = orbsdk_raw_fcntl(p[0], 4 /* F_SETFL */, (fl < 0 ? 0 : fl) | 0x40 /* O_ASYNC */);
  int e2 = errno;
  (void)!write(p[1], "x", 1);
  for (int i = 0; i < 100 && !g_sig_seen[23] && !g_sig_seen[29]; ++i) sceKernelUsleep(1000);
  say("s.signum    SIGIO: install 23 rc %d, 29 rc %d; F_SETOWN rc %d errno %d, F_SETFL|O_ASYNC rc %d errno %d; delivered 23 x%d, 29 x%d   <- FreeBSD 23, Linux 29",
      ia, ib, r1, e1, r2, e2, g_sig_seen[23], g_sig_seen[29]);
  restore(23);
  restore(29);
  close(p[0]);
  close(p[1]);
  say("s.signum    header: SIGBUS %d SIGUSR1 %d SIGUSR2 %d SIGCHLD %d SIGSTOP %d SIGIO %d SIGSYS %d   <- FreeBSD: 10 30 31 20 17 23 12",
      SIGBUS, SIGUSR1, SIGUSR2, SIGCHLD, SIGSTOP, SIGIO, SIGSYS);
}

/* SIGBUS: the handler maps anonymous memory over the faulting page so the access retries and
 * succeeds. If the kernel sends something neither handler catches, the program dies here, after
 * "done", with the answer in the crash report. */
void* volatile g_bus_page;
volatile int g_bus_sig;
void on_bus(int s) {
  g_bus_sig = s;
  void* res = nullptr;
  sceKernelMmap(g_bus_page, 16384, 3, 0x1000 | 0x10 /* MAP_ANON|MAP_FIXED */ | 0x2, -1, 0, &res);
}

} // namespace

/* ⚠ THIS PROBE WAS WRITTEN FOR musl's abort AND NOTHING IT LOOKED FOR EXISTS ANY MORE (ORB-64).
 * musl's was: raise(6); block all; reset 6 to default; raise(6); sigprocmask(1, {6}) read as Linux
 * UNBLOCK; hlt - so a SIGABRT handler that returned got past the first raise, and signal 10 or 11
 * in the crash report meant the hlt had been reached because `how` was read as FreeBSD's BLOCK.
 *
 * What runs now is liborbis-compat's abort (runtime/libc-fixes/src/orbis_abort_report.c, forced
 * with -Wl,-u,abort): it reports through klog, then raise(SIGABRT) and _Exit(134). There is no
 * second raise, no sigprocmask and no hlt, so the 10/11 outcome this probe reads for cannot occur
 * and signal 6 says nothing about a mask. FreeBSD's own abort.c underneath it uses
 * __libc_sigprocmask(SIG_SETMASK, ...) and also never executes a hlt.
 *
 * It is left in because reaching abort() at all, and seeing the report line come out, is still
 * worth one line of a console run - but the expectation below is stale and is NOT evidence of a
 * mask bug either way. ORB-67 decides what this probe should assert. */
void abort_probe_last() {
  int r = install(6, on_any);
  say("s.abort     SIGABRT handler that returns installed rc %d; calling abort() (liborbis-compat's). Expect the abort report line, then signal 6", r);
  abort();
}

void sigbus_probe_last() {
  const char* path = "/data/orbsdk-g1-bus.bin";
  int fd = sceKernelOpen(path, 0x2 | 0x200 /* O_RDWR|O_CREAT, FreeBSD */, 0644);
  int rt = orbsdk_raw_ftruncate(fd, 4096);
  void* m = nullptr;
  int rm = sceKernelMmap(nullptr, 65536, 3, 0x1 /* MAP_SHARED */, fd, 0, &m);
  say("s.sigbus    open %d, ftruncate rc %d, file mapping 64 KiB over a 4 KiB file rc %#x", fd, rt, (unsigned)rm);
  if (rm != 0 || !m) return;
  g_bus_page = (char*)m + 32768;
  int i7 = install(7, on_bus), i10 = install(10, on_bus), i11 = install(11, on_bus);
  say("s.sigbus    handlers 7 rc %d, 10 rc %d, 11 rc %d; touching +32K — a crash right after this line means none caught it", i7, i10, i11);
  static_cast<volatile char*>(m)[32768] = 1;
  say("s.sigbus    kernel sent %d   <- FreeBSD SIGBUS 10, Linux SIGBUS 7, 11 = SIGSEGV (no discrimination)", g_bus_sig);
  restore(7);
  restore(10);
  restore(11);
}

/* ORB-33: the granularity direct memory enforces. Small on purpose: the console has hung once on a
 * mapping call that populated a large range eagerly. Every allocation is at most 64 KiB, released
 * before the next, and every line is printed BEFORE its call, so a hang names the call. */
void direct_memory_probe_last() {
  const int64_t end = (int64_t)sceKernelGetDirectMemorySize();
  say("d.size      direct memory size %#lx", (unsigned long)end);
  const size_t lens[] = {4096, 16384, 65536};
  const size_t aligns[] = {4096, 16384, 65536, 0x200000};
  for (size_t len : lens)
    for (size_t al : aligns) {
      say("d.alloc     len %#zx align %#zx ...", len, al);
      int64_t phys = -1;
      int r = sceKernelAllocateDirectMemory(0, end, len, al, 0 /* WB_ONION */, &phys);
      say("d.alloc     len %#zx align %#zx: rc %#x phys %#lx (phys %% align %#lx)", len, al, (unsigned)r,
          (unsigned long)phys, r == 0 ? (unsigned long)(phys % (int64_t)al) : 0ul);
      if (r == 0) sceKernelReleaseDirectMemory(phys, len);
    }

  int64_t phys = -1;
  int ra = sceKernelAllocateDirectMemory(0, end, 65536, 65536, 0, &phys);
  say("d.map       backing 64 KiB at %#lx rc %#x", (unsigned long)phys, (unsigned)ra);
  if (ra != 0) return;
  const size_t mlens[] = {4096, 16384, 65536};
  const size_t maligns[] = {16384, 65536};
  for (size_t ml : mlens)
    for (size_t ma : maligns) {
      say("d.map       len %#zx align %#zx ...", ml, ma);
      void* va = nullptr;
      int rm = sceKernelMapDirectMemory(&va, ml, 3 /* CPU_RW */, 0, phys, ma);
      if (rm == 0 && va) {
        static_cast<volatile char*>(va)[0] = 1;
        static_cast<volatile char*>(va)[ml - 1] = 1;
      }
      say("d.map       len %#zx align %#zx: rc %#x va %p (va %% align %#lx)%s", ml, ma, (unsigned)rm, va,
          rm == 0 ? (unsigned long)((uintptr_t)va % ma) : 0ul, rm == 0 ? ", first and last byte written" : "");
      if (rm == 0) sceKernelMunmap(va, ml);
    }
  /* a mapping that starts inside the allocation, at 4 KiB and at 16 KiB */
  for (int64_t off : {(int64_t)4096, (int64_t)16384}) {
    say("d.map       phys +%#lx len 16K ...", (unsigned long)off);
    void* va = nullptr;
    int rm = sceKernelMapDirectMemory(&va, 16384, 3, 0, phys + off, 16384);
    say("d.map       phys +%#lx len 16K: rc %#x va %p", (unsigned long)off, (unsigned)rm, va);
    if (rm == 0) sceKernelMunmap(va, 16384);
  }
  sceKernelReleaseDirectMemory(phys, 65536);
  say("d.done      released");
}

namespace {

/* --- ORB-34: the corrected header, used the way a port uses it ----------------------------------- */
volatile int g_usr1_signo;
void on_usr1_named(int s) { g_usr1_signo = s; }
void on_alrm_named(int) {}

} // namespace

void check_signal_fix() {
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_usr1_named;
  int ri = sigaction(SIGUSR1, &sa, nullptr);
  g_usr1_signo = 0;
  int rk = kill(getpid(), SIGUSR1);
  for (int i = 0; i < 100 && !g_usr1_signo; ++i) sceKernelUsleep(1000);
  say("sig.usr1    SIGUSR1=%d: sigaction rc %d, kill rc %d, handler got %d   <- want 30, 0, 0, 30", SIGUSR1, ri, rk, g_usr1_signo);
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = SIG_DFL;
  sigaction(SIGUSR1, &sa, nullptr);

  sigset_t add, old, now;
  sigemptyset(&add);
  sigaddset(&add, SIGUSR2);
  int rb = pthread_sigmask(SIG_BLOCK, &add, &old);
  uint32_t blocked = raw_mask_word0();
  int rs = pthread_sigmask(SIG_SETMASK, &old, nullptr);
  uint32_t restored = raw_mask_word0();
  memcpy(&now, &old, sizeof now);
  say("sig.mask    SIG_BLOCK(SIGUSR2) rc %d -> word0 %#x (bit 30 %s); SIG_SETMASK(old) rc %d -> word0 %#x (%s)   <- want set, then back to the start",
      rb, blocked, (blocked >> 30) & 1 ? "set" : "NOT set", rs, restored,
      restored == *(uint32_t*)&now ? "restored" : "NOT restored");

  signal(SIGALRM, on_alrm_named);
  alignas(16) unsigned char a[32];
  memset(a, FILL, sizeof a);
  orbsdk_raw_sigaction(SIGALRM, nullptr, a);
  say("sig.signal  signal(SIGALRM) installed sa_flags %#x   <- want 0x2 (SA_RESTART)", at<uint32_t>(a, 8));
  restore(SIGALRM);

  sigset_t rt;
  sigemptyset(&rt);
  int ra = sigaddset(&rt, SIGRTMIN + 5);
  say("sig.rt      SIGRTMIN %d SIGRTMAX %d NSIG %d; sigaddset(SIGRTMIN+5) rc %d, sigismember %d   <- want 65 126 32, 0, 1 (NSIG is FreeBSD's 32 since ORB-18; musl said 129)",
      SIGRTMIN, SIGRTMAX, NSIG, ra, sigismember(&rt, SIGRTMIN + 5));
}

namespace {

} // namespace

void measure_kernel_structs() {
  probe_rusage_and_time();
  probe_iovec_pollfd();
  probe_kevent();
  probe_sockaddr();
  probe_umtx();
  probe_sigaction();
  probe_sa_onstack();
  probe_signal_numbers();
  probe_sigmask_how();
}

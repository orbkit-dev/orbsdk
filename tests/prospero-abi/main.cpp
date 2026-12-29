// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What the PlayStation 5's kernel writes and answers, for abi/prospero_abi.h (orb-ps5.5). The probes of the
// PlayStation 4 run unchanged, from its own file; the rest is here. Each step says its name first and a fault
// ends the step, not the program. It ends by returning from main.
#include "../g1-smoke/measure_structs.cpp"

#include <dirent.h>
#include <fcntl.h>
#include <pthread_np.h>
#include <semaphore.h>
#include <setjmp.h>
#include <sys/mman.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <sys/ucontext.h>

extern "C" int32_t sceKernelMprotect(const void* addr, size_t len, int prot);

namespace {

sigjmp_buf g_step;
volatile int g_step_signal;
void on_fault(int sig) {
  g_step_signal = sig;
  siglongjmp(g_step, 1);
}
// A refused system call returns ENOSYS to its caller after this.
void on_sigsys(int) { say("!! SIGSYS: the system call of this step is refused"); }

void step(const char* name, void (*body)()) {
  say("step %s", name);
  for (int sig : {SIGSEGV, SIGBUS, SIGILL, SIGFPE}) signal(sig, on_fault);
  signal(SIGSYS, on_sigsys);
  if (sigsetjmp(g_step, 1) == 0) body();
  else say("!! step %s ended by signal %d", name, g_step_signal);
}

// --- stat and dirent ---------------------------------------------------------------------------------------
constexpr const char* kDir = "/data/orbsdk-abi-test";
constexpr const char* kFile = "/data/orbsdk-abi-test/file.bin";

void raw_stat(const char* tag, const char* path) {
  alignas(16) unsigned char raw[256];
  memset(raw, FILL, sizeof raw);
  errno = 0;
  const int rc = ::stat(path, reinterpret_cast<struct stat*>(raw));
  say("a.stat      %s rc %d errno %d, wrote %zu of 256; mode@08 0%o nlink@0a %u uid@0c %u size@48 %lld blocks@50 %lld", tag, rc,
      errno, written(raw, sizeof raw), at<uint16_t>(raw, 8), at<uint16_t>(raw, 10), at<uint32_t>(raw, 12),
      (long long)at<int64_t>(raw, 0x48), (long long)at<int64_t>(raw, 0x50));
  for (size_t o = 0; o < 0x80; o += 32) { char t[32]; snprintf(t, sizeof t, "a.stat      +%02zx", o); hex(t, raw + o, 32); }
}

void probe_files() {
  mkdir(kDir, 0755);
  const int fd = open(kFile, O_RDWR | O_CREAT | O_TRUNC, 0640);
  char b[0x1234] = {};
  say("a.open      fd %d, write %zd   <- want 4660", fd, write(fd, b, sizeof b));
  raw_stat("file 0640, 4660 bytes", kFile);
  raw_stat("directory", kDir);
  raw_stat("/app0/eboot.bin", "/app0/eboot.bin");
  say("a.stat      header: sizeof %zu, st_blksize @%zu, st_flags @%zu, st_birthtim @%zu", sizeof(struct stat),
      offsetof(struct stat, st_blksize), offsetof(struct stat, st_flags), offsetof(struct stat, st_birthtim));
  close(fd);
  const int ap = open(kFile, O_WRONLY | O_APPEND);
  (void)!write(ap, b, 6);
  say("a.oflags    after O_APPEND the end is %lld   <- want 4666", (long long)lseek(ap, 0, SEEK_CUR));
  close(ap);
  close(open(kFile, O_WRONLY | O_TRUNC));
  struct stat st = {};
  ::stat(kFile, &st);
  say("a.oflags    after O_TRUNC the size is %lld   <- want 0", (long long)st.st_size);

  alignas(16) static unsigned char raw[0x10000];
  memset(raw, FILL, sizeof raw);
  long base = 0;
  const int d = open(kDir, O_RDONLY | O_DIRECTORY);
  const int n = getdirentries(d, reinterpret_cast<char*>(raw), sizeof raw, &base);
  close(d);
  say("a.dirent    getdirentries %d errno %d", n, n < 0 ? errno : 0);
  for (int o = 0, i = 0; o + 8 < n && i < 4; ++i) {
    const unsigned reclen = at<uint16_t>(raw, o + 4);
    say("a.dirent    @%d fileno@0 %u reclen@4 %u type@6 %u namlen@7 %u name@8 '%.40s'", o, at<uint32_t>(raw, o), reclen,
        raw[o + 6], raw[o + 7], reinterpret_cast<char*>(raw + o + 8));
    if (reclen == 0) break;
    o += int(reclen);
  }
}

// --- errno, where the kernel picks the value ----------------------------------------------------------------
void answered(const char* what, int got, int header) {
  say("a.errno     %-28s kernel %3d header %3d %s", what, got, header, got == header ? "same" : "DIFFERENT");
}
#define ERRNO_OF(expr) ([&] { errno = 0; const long r = long(expr); return r < 0 ? errno : 0; }())

void probe_errno() {
  char b[8] = {};
  const int fd = open(kFile, O_RDWR | O_CREAT, 0640);
  answered("open missing ENOENT", ERRNO_OF(open("/data/orbsdk-abi-test/none", O_RDONLY)), ENOENT);
  answered("O_CREAT|O_EXCL EEXIST", ERRNO_OF(open(kFile, O_CREAT | O_EXCL | O_RDWR, 0640)), EEXIST);
  answered("path under a file ENOTDIR", ERRNO_OF(open("/data/orbsdk-abi-test/file.bin/x", O_RDONLY)), ENOTDIR);
  answered("O_DIRECTORY of a file ENOTDIR", ERRNO_OF(open(kFile, O_RDONLY | O_DIRECTORY)), ENOTDIR);
  answered("write a directory EISDIR", ERRNO_OF(open(kDir, O_RDWR)), EISDIR);
  answered("rmdir not empty ENOTEMPTY", ERRNO_OF(rmdir(kDir)), ENOTEMPTY);
  answered("read closed fd EBADF", ERRNO_OF(read(999, b, 1)), EBADF);
  answered("lseek whence 9 EINVAL", ERRNO_OF(lseek(fd, 0, 9)), EINVAL);
  char longname[400] = "/data/orbsdk-abi-test/";
  memset(longname + strlen(longname), 'n', 300);
  answered("300-byte name ENAMETOOLONG", ERRNO_OF(open(longname, O_RDONLY)), ENAMETOOLONG);
  close(fd);
  int p[2] = {-1, -1};
  pipe(p);
  answered("lseek a pipe ESPIPE", ERRNO_OF(lseek(p[0], 0, SEEK_SET)), ESPIPE);
  fcntl(p[0], F_SETFL, O_NONBLOCK);
  answered("empty pipe EAGAIN", ERRNO_OF(read(p[0], b, 1)), EAGAIN);
  answered("getsockname of a pipe ENOTSOCK", ERRNO_OF([&] { socklen_t l = 8; return getsockname(p[0], (sockaddr*)b, &l); }()), ENOTSOCK);
  signal(SIGPIPE, SIG_IGN);
  close(p[0]);
  answered("write a broken pipe EPIPE", ERRNO_OF(write(p[1], b, 1)), EPIPE);
  close(p[1]);
  pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
  pthread_mutex_lock(&m);
  answered("trylock EBUSY", pthread_mutex_trylock(&m), EBUSY);
  pthread_mutex_unlock(&m);
  pthread_mutexattr_t ma;
  pthread_mutexattr_init(&ma);
  pthread_mutexattr_settype(&ma, PTHREAD_MUTEX_ERRORCHECK);
  pthread_mutex_t e;
  pthread_mutex_init(&e, &ma);
  pthread_mutex_lock(&e);
  answered("errorcheck relock EDEADLK", pthread_mutex_lock(&e), EDEADLK);
  pthread_mutex_unlock(&e);
  pthread_mutexattr_settype(&ma, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_t r;
  pthread_mutex_init(&r, &ma);
  pthread_mutex_lock(&r);
  say("a.mutex     recursive relock %d   <- want 0", pthread_mutex_trylock(&r));
  pthread_cond_t c = PTHREAD_COND_INITIALIZER;
  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  ts.tv_sec += 1;
  pthread_mutex_lock(&m);
  const uint64_t c0 = sceKernelGetProcessTimeCounter();
  const int tr = pthread_cond_timedwait(&c, &m, &ts);
  pthread_mutex_unlock(&m);
  answered("cond_timedwait ETIMEDOUT", tr, ETIMEDOUT);
  say("a.cond      the wait of 1000 ms took %.0f ms", ms_since(c0));
}

void probe_sockets() {
  sockaddr_in a = {};
  a.sin_len = sizeof a;
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  const int s = socket(AF_INET, SOCK_STREAM, 0), t = socket(AF_INET, SOCK_STREAM, 0);
  const int one = 1;
  const int so = setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  int back = 0;
  socklen_t l = sizeof back;
  const int go = getsockopt(s, SOL_SOCKET, SO_REUSEADDR, &back, &l);
  say("a.sockopt   SOL_SOCKET %#x SO_REUSEADDR %#x: set %d, get %d value %d len %u", SOL_SOCKET, SO_REUSEADDR, so, go, back, l);
  answered("send unconnected ENOTCONN", ERRNO_OF(send(t, "x", 1, MSG_NOSIGNAL)), ENOTCONN);
  bind(s, (sockaddr*)&a, sizeof a);
  l = sizeof a;
  getsockname(s, (sockaddr*)&a, &l);
  answered("bind a used port EADDRINUSE", ERRNO_OF(bind(t, (sockaddr*)&a, sizeof a)), EADDRINUSE);
  // s is bound and does not listen, so a connection to its port is refused.
  fcntl(t, F_SETFL, O_NONBLOCK);
  int e = ERRNO_OF(connect(t, (sockaddr*)&a, sizeof a));
  if (e == EINPROGRESS) {
    say("a.errno     connect answers EINPROGRESS %d", e);
    pollfd pf = {t, POLLOUT, 0};
    poll(&pf, 1, 1000);
    l = sizeof e;
    getsockopt(t, SOL_SOCKET, SO_ERROR, &e, &l);
  }
  answered("connect refused ECONNREFUSED", e, ECONNREFUSED);
  close(s);
  close(t);
}

// --- pthread types: how much of each object an init writes ---------------------------------------------------
template <class T, class F> void object(const char* name, F init) {
  alignas(16) unsigned char b[256];
  memset(b, FILL, sizeof b);
  const int rc = init(reinterpret_cast<T*>(b));
  const size_t w = written(b, sizeof b);
  say("a.pthread   %-22s rc %d wrote %zu, sizeof %zu %s", name, rc, w, sizeof(T), w <= sizeof(T) ? "fits" : "TOO SMALL");
}

void probe_pthread_types() {
  object<pthread_mutex_t>("mutex", [](auto* p) { return pthread_mutex_init(p, nullptr); });
  object<pthread_cond_t>("cond", [](auto* p) { return pthread_cond_init(p, nullptr); });
  object<pthread_rwlock_t>("rwlock", [](auto* p) { return pthread_rwlock_init(p, nullptr); });
  object<pthread_attr_t>("attr", [](auto* p) { return pthread_attr_init(p); });
  object<pthread_mutexattr_t>("mutexattr", [](auto* p) { return pthread_mutexattr_init(p); });
  object<pthread_condattr_t>("condattr", [](auto* p) { return pthread_condattr_init(p); });
  object<pthread_rwlockattr_t>("rwlockattr", [](auto* p) { return pthread_rwlockattr_init(p); });
  object<pthread_barrier_t>("barrier", [](auto* p) { return pthread_barrier_init(p, nullptr, 1); });
  object<pthread_barrierattr_t>("barrierattr", [](auto* p) { return pthread_barrierattr_init(p); });
  object<pthread_spinlock_t>("spinlock", [](auto* p) { return pthread_spin_init(p, 0); });
  object<pthread_key_t>("key", [](auto* p) { return pthread_key_create(p, nullptr); });
  object<sem_t>("sem", [](auto* p) { return sem_init(p, 0, 1); });
  alignas(16) unsigned char once[64];
  memset(once, FILL, sizeof once);
  pthread_once_t start = PTHREAD_ONCE_INIT;
  memcpy(once, &start, sizeof start);
  static int runs;
  const int rc = pthread_once(reinterpret_cast<pthread_once_t*>(once), [] { runs++; });
  pthread_once(reinterpret_cast<pthread_once_t*>(once), [] { runs++; });
  hex("a.pthread   once", once, 32);
  say("a.pthread   once rc %d, ran %d time(s), sizeof %zu", rc, runs, sizeof(pthread_once_t));
}

void probe_threads() {
  pthread_attr_t a;
  size_t size = 0;
  pthread_attr_init(&a);
  pthread_attr_getstacksize(&a, &size);
  say("a.stack     a fresh attr says %zu", size);
  const int rg = pthread_attr_get_np(pthread_self(), &a);
  pthread_attr_getstacksize(&a, &size);
  say("a.stack     the main thread has %zu, rc %d", size, rg);
  pthread_attr_destroy(&a);
  for (size_t n : {4096, 8192, 16383, 16384}) {
    pthread_attr_init(&a);
    const int rs = pthread_attr_setstacksize(&a, n);
    int ran = 0, rc = -1;
    pthread_t t;
    if (rs == 0 && n >= 16384) {
      rc = pthread_create(&t, &a, [](void* p) -> void* { *static_cast<int*>(p) = 1; return nullptr; }, &ran);
      if (rc == 0) pthread_join(t, nullptr);
    }
    say("a.stack     setstacksize(%zu) rc %d, create rc %d, ran %d", n, rs, rc, ran);
    pthread_attr_destroy(&a);
  }
  say("a.cpus      online %ld configured %ld", sysconf(_SC_NPROCESSORS_ONLN), sysconf(_SC_NPROCESSORS_CONF));
}

// --- clock ids, stack_t, mmap, the page ----------------------------------------------------------------------
void probe_clocks() {
  const int ids[] = {0, 1, 2, 4};
  int64_t a[4][2] = {}, b[4][2] = {};
  const uint64_t c0 = sceKernelGetProcessTimeCounter();
  for (int i = 0; i < 4; i++) sceKernelClockGettime(ids[i], a[i]);
  while (ms_since(c0) < 150) {}
  sceKernelUsleep(150000);
  for (int i = 0; i < 4; i++) sceKernelClockGettime(ids[i], b[i]);
  for (int i = 0; i < 4; i++)
    say("a.clock     id %d advanced %.0f ms of %.0f", ids[i], double(b[i][0] - a[i][0]) * 1e3 + double(b[i][1] - a[i][1]) / 1e6, ms_since(c0));
}

void probe_stack_t() {
  uint64_t set[3] = {reinterpret_cast<uint64_t>(g_alt), sizeof g_alt, 0}, old[4] = {~0ull, ~0ull, ~0ull, ~0ull};
  const int rs = orbsdk_raw_sigaltstack(set, nullptr), rg = orbsdk_raw_sigaltstack(nullptr, old);
  say("a.stack_t   set %d get %d: @0 %s @8 %#llx @16 %#x   <- want our sp, 0x10000, 0", rs, rg, old[0] == set[0] ? "our sp" : "OTHER",
      (unsigned long long)old[1], unsigned(old[2]));
  const uint64_t off[3] = {0, 0, 4};
  const int rd = orbsdk_raw_sigaltstack(off, nullptr);
  orbsdk_raw_sigaltstack(nullptr, old);
  say("a.stack_t   SS_DISABLE 4: rc %d, flags back %#x", rd, unsigned(old[2]));
}

void probe_mmap() {
  void *p = nullptr, *q = nullptr;
  const int rb = sceKernelMmap(nullptr, 65536, 3, 0x1002, -1, 0, &p), rl = sceKernelMmap(nullptr, 65536, 3, 0x22, -1, 0, &q);
  say("a.mmap      flags 0x1002 rc %#x, Linux's 0x22 rc %#x   <- want 0 and an error", unsigned(rb), unsigned(rl));
  if (rl == 0 && q) sceKernelMunmap(q, 65536);
  if (rb != 0) return;
  const int rp = sceKernelMprotect(static_cast<char*>(p) + 4096, 4096, 1);
  say("a.page      mprotect [+4K,+8K) read-only rc %#x; a write at +16K, then at +8K", unsigned(rp));
  static_cast<volatile char*>(p)[16384] = 1;
  say("a.page      the write at +16K works; signal at +8K means pages of 16 KiB");
  static_cast<volatile char*>(p)[8192] = 1;
  say("a.page      the write at +8K works: the page is smaller than 16 KiB");
}

// --- the signal frame ----------------------------------------------------------------------------------------
constexpr size_t kFrame = 0x600;
unsigned char g_uc[kFrame], g_si[0x60];
volatile int g_uc_signal;
sigjmp_buf g_uc_jump;
extern "C" char orbsdk_abi_fault[];
void on_frame(int sig, siginfo_t* si, void* uc) {
  g_uc_signal = sig;
  memcpy(g_si, si, sizeof g_si);
  memcpy(g_uc, uc, kFrame);
  siglongjmp(g_uc_jump, 1);
}

// Each register holds its own number, so that a word in the frame names its register.
__attribute__((noinline)) void fault_at(uint64_t address) {
  char room[kFrame * 2];  // the copy above reads past the frame, into this
  asm volatile("" : : "r"(room) : "memory");
  const uint64_t base = 0x5E57000000000000ull;
  asm volatile(
      "movq %1, %%xmm5\n\t"
      "movq %0, %%rdi\n\t"
      "leaq 0x02(%1), %%rsi\n\t"
      "leaq 0x03(%1), %%rdx\n\t"
      "leaq 0x04(%1), %%rcx\n\t"
      "leaq 0x05(%1), %%r8\n\t"
      "leaq 0x06(%1), %%r9\n\t"
      "leaq 0x08(%1), %%rbx\n\t"
      "leaq 0x10(%1), %%r10\n\t"
      "leaq 0x11(%1), %%r11\n\t"
      "leaq 0x12(%1), %%r12\n\t"
      "leaq 0x13(%1), %%r13\n\t"
      "leaq 0x14(%1), %%r14\n\t"
      "leaq 0x15(%1), %%r15\n\t"
      ".globl orbsdk_abi_fault\norbsdk_abi_fault:\n\t"
      "movq (%%rdi), %%rdi\n\t"
      : : "S"(address), "a"(base)
      : "rdi", "rdx", "rcx", "r8", "r9", "rbx", "r10", "r11", "r12", "r13", "r14", "r15", "xmm5", "memory");
}

void frame_of(const char* what, uint64_t address) {
  struct sigaction sa = {};
  sa.sa_sigaction = on_frame;
  sa.sa_flags = SA_SIGINFO;
  sigaction(SIGSEGV, &sa, nullptr);
  sigaction(SIGBUS, &sa, nullptr);
  g_uc_signal = 0;
  if (sigsetjmp(g_uc_jump, 1) == 0) fault_at(address);
  say("a.frame     %s %#llx: signal %d, rip was %p", what, (unsigned long long)address, g_uc_signal, (void*)orbsdk_abi_fault);
  if (!g_uc_signal) return;
  for (size_t o = 0; o < sizeof g_si; o += 32) { char t[32]; snprintf(t, sizeof t, "a.siginfo   +%02zx", o); hex(t, g_si + o, 32); }
  for (size_t o = 0; o + 8 <= kFrame; o += 8) {
    const uint64_t w = at<uint64_t>(g_uc, o);
    if ((w >> 48) == 0x5E57) say("a.frame     +0x%03zx register 0x%02x", o, unsigned(w & 0xff));
    else if (w == address) say("a.frame     +0x%03zx the address (rdi, or the fault's)", o);
    else if (w == reinterpret_cast<uint64_t>(orbsdk_abi_fault)) say("a.frame     +0x%03zx rip", o);
    else if (w == 0x43 || w == 0x3b) say("a.frame     +0x%03zx %s", o, w == 0x43 ? "cs" : "ss");
  }
  for (size_t o = 0; o < 0x1c0; o += 32) { char t[32]; snprintf(t, sizeof t, "a.frame     +%03zx", o); hex(t, g_uc + o, 32); }
}
void probe_frame() {
  say("a.frame     header: uc_mcontext @%#zx, mc_rdi @%#zx, mc_rip @%#zx, mc_rsp @%#zx, mc_fpstate @%#zx, sizeof(ucontext_t) %#zx",
      offsetof(ucontext_t, uc_mcontext), offsetof(ucontext_t, uc_mcontext.mc_rdi), offsetof(ucontext_t, uc_mcontext.mc_rip),
      offsetof(ucontext_t, uc_mcontext.mc_rsp), offsetof(ucontext_t, uc_mcontext.mc_fpstate), sizeof(ucontext_t));
  say("a.siginfo   header: sizeof %zu, si_code @%zu, si_addr @%zu, si_value @%zu", sizeof(siginfo_t), offsetof(siginfo_t, si_code),
      offsetof(siginfo_t, si_addr), offsetof(siginfo_t, si_value));
  frame_of("unmapped address", 0x10d10);
  frame_of("non-canonical address", 0xD1D1D1D100000008ull);
}

// --- static TLS: where the loader's block is against the thread pointer ---------------------------------------
thread_local volatile uint64_t g_tls = 0x7157'0000'0000'0001ull;
void probe_tls() {
  uintptr_t tp = 0, dtv = 0;
  asm("movq %%fs:0, %0" : "=r"(tp));
  asm("movq %%fs:8, %0" : "=r"(dtv));
  say("a.tls       tp %#lx, the variable at tp-%#lx, its value %s", (unsigned long)tp, (unsigned long)(tp - uintptr_t(&g_tls)),
      g_tls == 0x7157'0000'0000'0001ull ? "right" : "WRONG");
  const uint64_t* d = reinterpret_cast<const uint64_t*>(dtv);
  say("a.tls       dtv %#llx %#llx, the first block at tp-%#llx", (unsigned long long)d[0], (unsigned long long)d[1],
      (unsigned long long)(tp - d[2]));
}

void cleanup() {
  const int a = unlink(kFile), b = rmdir(kDir), c = unlink("/data/orbsdk-g1-bus.bin");
  say("a.cleanup   %d %d %d   <- want 0 0 0", a, b, c);
}

} // namespace

int main() {
  say("orbsdk PS5 ABI probe, " __DATE__ " " __TIME__);
  step("files", probe_files);
  step("time", probe_rusage_and_time);
  step("clocks", probe_clocks);
  step("pollfd", probe_iovec_pollfd);
  step("kevent", probe_kevent);
  step("sockaddr", probe_sockaddr);
  step("sockets", probe_sockets);
  step("errno", probe_errno);
  step("pthread types", probe_pthread_types);
  step("threads", probe_threads);
  step("tls", probe_tls);
  step("sigaction", probe_sigaction);
  step("stack_t", probe_stack_t);
  step("sa_onstack", probe_sa_onstack);
  step("signal numbers", probe_signal_numbers);
  step("sigmask", probe_sigmask_how);
  step("signals by name", check_signal_fix);
  step("frame", probe_frame);
  step("mmap", probe_mmap);
  step("umtx", probe_umtx);
  step("sigbus", sigbus_probe_last);
  step("cleanup", cleanup);
  step("direct memory", direct_memory_probe_last);
  say("done; returning from main");
  return 0;
}

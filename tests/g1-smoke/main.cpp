/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Gate G1 on hardware: does a C++ runtime we built ourselves behave where the SDK's prebuilt one
 * did not? Four questions, each one the reason a piece of machinery exists in the predecessor
 * overlay. See ORB-1.
 *
 * This REPORTS rather than asserts. One run has to answer all four, because each round trip to the
 * console costs a person getting up. A test that stops at the first failure would answer one.
 *
 * Output goes to stdout, which this console routes to klog, and nowhere else. klog is the one
 * stream that also carries the kernel's own crash reports, so a result file on /data would show
 * less and be harder to get at.
 *
 * ⚠ A SIGSYS crash dump in klog immediately after "done" is this console's normal exit path, not a
 * failure of the test. Judge the run by the lines before it.
 */
#include <algorithm>
#include <atomic>
#include <chrono>
#include <concepts>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <filesystem>
#include <iostream>
#include <mutex>
#include <pthread.h>
#include <pthread_np.h>
#include <random>
#include <glob.h>
#include <climits>
#include <cstdlib>
#include <csignal>
#include <ctime>
#include <sys/mman.h>
#include <string>
#include <thread>
#include <vector>

#include <cerrno>
#include <cstddef>
#include <cstdarg>
#include <cstdint>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

/* The layout this binary is compiled with must be the kernel's, or a passing file_size proves
 * nothing: it could be the overlay's interposer reading the raw buffer. These are the offsets in
 * abi/orbis_abi.h under [KERNEL], and they fail the compile rather than the run. */
static_assert(sizeof(mode_t) == 2, "mode_t is not 16-bit: sysroot/headers/bits/alltypes.h is not in effect");
static_assert(offsetof(struct stat, st_nlink) == 0x0a, "st_nlink is not where the kernel writes it");
static_assert(offsetof(struct stat, st_size) == 0x48, "st_size is not where the kernel writes it");


/* Kernel entry points, called directly: the overlay still interposes clock_gettime, mmap and
 * pthread_create, so measuring through those would measure the overlay. */
extern "C" {
int32_t  sceKernelClockGettime(int32_t clockId, struct timespec* tp);
uint64_t sceKernelGetProcessTimeCounter(void);
uint64_t sceKernelGetProcessTimeCounterFrequency(void);
int32_t  sceKernelMmap(void* addr, size_t len, int prot, int flags, int fd, off_t off, void** res);
int32_t  sceKernelMunmap(void* addr, size_t len);
int32_t  sceKernelMprotect(const void* addr, size_t len, int prot);
int32_t  sceKernelUsleep(uint32_t usec);
/* libkernel's sigaltstack, under a name the overlay's sigaltstack macro does not touch. libc.a has no
 * static sigaltstack, so this resolves to the kernel's own, which takes FreeBSD's stack_t. */
int orbsdk_raw_sigaltstack(const void* ss, void* old) __asm__("sigaltstack");
}

void measure_kernel_structs(); /* measure_structs.cpp */

/* ORB-4 criterion 5: a constructor with a priority lands in .init_array.N, which the linker script
 * must collect before the unprioritised ones. g_order records who ran first. */
static int g_ctor_seq = 0;
struct PrioritisedCtor { int at; PrioritisedCtor() : at(++g_ctor_seq) {} };
struct PlainCtor { int at; PlainCtor() : at(++g_ctor_seq) {} };
PlainCtor g_plain_ctor;
__attribute__((init_priority(200))) PrioritisedCtor g_prio_ctor;
/* ORB-36: the crt must walk .init_array exactly once; a second walk makes this 2. */
static int g_crt_ctor_runs = 0;
__attribute__((constructor)) static void crt_ctor_probe() { ++g_crt_ctor_runs; }
extern "C" void* sceKernelGetProcParam(void);
extern "C" int32_t sceKernelAvailableFlexibleMemorySize(size_t*);
extern "C" const char* __progname;
extern "C" const long* __orbsdk_entry_ap;  /* runtime/crt/crt1.c: the block the loader passed in %rdi */
void sigbus_probe_last();
void abort_probe_last();
void check_signal_fix();
void direct_memory_probe_last();

namespace {

void say(const char* fmt, ...) {
  char buf[512];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  if (n < 0) return;
  if (n > (int)sizeof(buf) - 1) n = sizeof(buf) - 1;
  buf[n] = '\n';
  (void)!write(1, buf, (size_t)n + 1);
}

/* 1. C++20. libc++ 11's <concepts> is a synopsis-only stub, which is the whole reason OpenGothic
 *    carries ps4/cxx20shim/. If this file compiled at all, this already passed. */
template <std::integral T>
T twice(T v) {
  return v * 2;
}

/* 2. std::condition_variable::wait_for. The prebuilt libc++ compares the pthread return against
 *    Linux's ETIMEDOUT 110; this kernel returns FreeBSD's 60, so every timeout threw instead of
 *    returning cv_status::timeout. orbis-compat rebuilds condition_variable to fix it. */
void check_condition_variable() {
  std::mutex m;
  std::condition_variable cv;
  std::unique_lock<std::mutex> lk(m);
  auto t0 = std::chrono::steady_clock::now();
  std::cv_status st;
  try {
    st = cv.wait_for(lk, std::chrono::milliseconds(120));
  } catch (const std::exception& e) {
    say("cv          THREW: %s   <- ETIMEDOUT still wrong", e.what());
    return;
  }
  auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now() - t0)
                .count();
  say("cv          %s after %lld ms   <- want timeout, 120 ms",
      st == std::cv_status::timeout ? "timeout" : "no_timeout", (long long)ms);
}

/* 3. std::filesystem::file_size. mode_t is 32-bit in the SDK's headers and 16-bit in the kernel, so
 *    every field after it sits at the wrong offset and st_size reads as 0. That single zero made
 *    OpenGothic drop all fifteen game archives silently. orbis-compat interposes four stat calls to
 *    translate. If our headers narrowed mode_t and our libc++ was built against them, the
 *    interposers are unnecessary and this reports the real size. */
void check_filesystem() {
  const char* path = "/data/orbsdk-g1-probe.bin";
  int fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0644);
  if (fd < 0) {
    say("file_size   CANNOT WRITE PROBE: errno %d", errno);
    return;
  }
  char blob[4096];
  std::memset(blob, 'x', sizeof(blob));
  ssize_t w = write(fd, blob, sizeof(blob));
  close(fd);

  std::error_code ec;
  auto sz = std::filesystem::file_size(path, ec);
  say("file_size   wrote %lld, filesystem says %llu%s   <- want equal, nonzero",
      (long long)w, (unsigned long long)sz, ec ? " (error_code set)" : "");

  say("layout      mode_t %zu bytes, st_nlink @0x%02zx, st_size @0x%02zx   <- want 2, 0x0a, 0x48",
      sizeof(mode_t), offsetof(struct stat, st_nlink), offsetof(struct stat, st_size));

  struct stat st{};
  if (::stat(path, &st) == 0)
    say("stat        st_size %lld, st_mode 0%o, st_nlink %u",
        (long long)st.st_size, (unsigned)st.st_mode, (unsigned)st.st_nlink);
  else
    say("stat        FAILED errno %d", errno);
}

/* 5. st_nlink, measured rather than assumed. Runs 1-3 all read 0 at 0x0a for a freshly created
 *    file — with the overlay translating raw[0x0a] (runs 1, 2) and with the narrowed header reading
 *    it directly (run 3). So either the kernel writes 0 there, or 0x0a is not st_nlink. A directory
 *    distinguishes the two: on any filesystem that counts links it has at least 2. The raw bytes
 *    are dumped so the answer does not depend on any header being right. */
#if !defined(G1_NO_NLINK_CODE)
void dump_raw(const char* label, const char* path) {
  alignas(16) unsigned char raw[256];
  std::memset(raw, 0xAA, sizeof(raw));  /* a pattern the kernel would not write, to see coverage */
  if (::stat(path, reinterpret_cast<struct stat*>(raw)) != 0) {
    say("raw %-7s stat(%s) FAILED errno %d", label, path, errno);
    return;
  }
  char hex[3 * 32 + 1];
  for (int i = 0; i < 32; ++i) std::snprintf(hex + 3 * i, 4, "%02x ", raw[i]);
  say("raw %-7s 00: %s", label, hex);
  uint16_t at08, at0a, at0c;
  uint32_t at0c32;
  std::memcpy(&at08, raw + 0x08, 2);
  std::memcpy(&at0a, raw + 0x0a, 2);
  std::memcpy(&at0c, raw + 0x0c, 2);
  std::memcpy(&at0c32, raw + 0x0c, 4);
  say("raw %-7s u16@08 0%o  u16@0a %u  u16@0c %u  u32@0c %u", label, at08, at0a, at0c, at0c32);
  uint64_t q48 = 0, q50 = 0;
  std::memcpy(&q48, raw + 0x48, 8);
  std::memcpy(&q50, raw + 0x50, 8);
  say("raw %-7s u64@48 %llu (size)  u64@50 %llu (blocks)", label, (unsigned long long)q48, (unsigned long long)q50);
}
#endif

#if !defined(G1_NO_NLINK_CODE)
void check_nlink() {
  dump_raw("file", "/data/orbsdk-g1-probe.bin");
  dump_raw("dir", "/data");
  (void)::mkdir("/data/orbsdk-g1-dir", 0755);
  dump_raw("newdir", "/data/orbsdk-g1-dir");
}
#endif

/* 6. The stat family beyond stat(). The predecessor's stat interposer also provided the only working
 *    lstat and fstatat (libc.a stubs both to ENOSYS) and anchored relative paths for stat the way
 *    orbis_paths.o anchors them for open. Removing it without replacing those broke OpenGothic's load
 *    menu while every check above passed, because every check above used absolute paths through
 *    stat. These are the paths it missed. See doc-6. */
void check_stat_family() {
  const char* rel = "orbsdk-g1-rel.bin";
  int fd = open(rel, O_CREAT | O_WRONLY | O_TRUNC, 0644);
  if (fd >= 0) {
    char b[100] = {};
    (void)!write(fd, b, sizeof(b));
    close(fd);
  }
  struct stat st{};
  int rs = ::stat(rel, &st);
  say("stat rel    open rc %s, stat(\"%s\") rc %d errno %d size %lld   <- want rc 0, size 100",
      fd >= 0 ? "ok" : "FAILED", rel, rs, rs ? errno : 0, (long long)st.st_size);

  struct stat ls{};
  int rl = ::lstat("/data/orbsdk-g1-probe.bin", &ls);
  say("lstat       rc %d errno %d size %lld   <- want rc 0, size 4096 (ENOSYS=78 means libc.a's stub)",
      rl, rl ? errno : 0, (long long)ls.st_size);

  struct stat fa{};
  int rf = ::fstatat(AT_FDCWD, rel, &fa, 0);
  say("fstatat     AT_FDCWD rel rc %d errno %d size %lld   <- want rc 0, size 100",
      rf, rf ? errno : 0, (long long)fa.st_size);

  // ⚠ Not a discriminator. Measured 2026-09-21: this line reads the same with the transitional
  // stat archive and without it, because libc++'s directory_iterator over an absolute path takes the
  // entry type from readdir's d_type and never calls lstat. It checks that iteration works, not that
  // lstat does — the three lines above are what the negative control proved can fail.
  std::error_code ec;
  const char* dir = "/data/orbsdk-g1-dir";
  (void)::mkdir(dir, 0755);
  int f2 = open("/data/orbsdk-g1-dir/entry.bin", O_CREAT | O_WRONLY | O_TRUNC, 0644);
  if (f2 >= 0) close(f2);
  int n = 0, regular = 0;
  for (auto it = std::filesystem::directory_iterator(dir, ec);
       !ec && it != std::filesystem::directory_iterator(); it.increment(ec)) {
    ++n;
    if (it->is_regular_file(ec)) ++regular;
  }
  say("dir iter    %d entries, %d regular, error %s   <- want >= 1, >= 1, none",
      n, regular, ec ? ec.message().c_str() : "none");
}

/* 7. The numbers orbis_abi.h still took from the predecessor. Re-measured here so that abi/measure
 *    can say "reproduced by orbsdk" beside them. Everything is reported, nothing asserted. */
volatile sig_atomic_t g_si_ok = 0;
void on_usr1(int sig, siginfo_t* info, void*) {
  g_si_ok = (info != nullptr && info->si_signo == sig) ? 1 : -1;
}

double counter_ms(uint64_t a, uint64_t b) {
  return double(b - a) * 1000.0 / double(sceKernelGetProcessTimeCounterFrequency());
}

void measure_predecessor_numbers() {
  // --- threads: the main thread's own stack, and the minimum libkernel accepts ---------------
  // ⚠ pthread_attr_t is FreeBSD's opaque pointer here (decision-9), and pthread_attr_get_np writes
  // THROUGH it, so it must be pthread_attr_init'd first. An earlier version of this probe passed an
  // uninitialised attr and crashed the test before its first line of output.
  pthread_attr_t a;
  size_t main_stack = 0;
  int ri = pthread_attr_init(&a);
  int rg = ri == 0 ? pthread_attr_get_np(pthread_self(), &a) : -1;
  if (rg == 0) pthread_attr_getstacksize(&a, &main_stack);
  if (ri == 0) pthread_attr_destroy(&a);
  say("m.stack     main thread %zu B (init rc %d, get_np rc %d), PTHREAD_STACK_MIN in the header %d   <- predecessor: 2097152, 2048",
      main_stack, ri, rg, (int)PTHREAD_STACK_MIN);
  const size_t tries[] = {4096, 4097, 8192, 12288, 16383, 16384};
  char buf[160]; int off = 0;
  for (size_t n : tries) {
    pthread_attr_t b; pthread_attr_init(&b);
    int r = pthread_attr_setstacksize(&b, n);
    off += std::snprintf(buf + off, sizeof(buf) - off, "%zu->%d ", n, r);
    pthread_attr_destroy(&b);
  }
  say("m.stackmin  setstacksize rc: %s  (0 accepted, 22 EINVAL)", buf);

  // --- clock ids: what each id actually advances with -------------------------------------
  // 150 ms busy, then 150 ms asleep, timed by the process time counter. A wall clock sees ~300;
  // a user-CPU clock sees ~150 and stops while asleep.
  struct timespec s0[5], s1[5];
  const int ids[] = {0, 1, 2, 4};
  for (int id : ids) sceKernelClockGettime(id, &s0[id]);
  uint64_t c0 = sceKernelGetProcessTimeCounter();
  while (counter_ms(c0, sceKernelGetProcessTimeCounter()) < 150.0) {}
  sceKernelUsleep(150000);
  uint64_t c1 = sceKernelGetProcessTimeCounter();
  for (int id : ids) sceKernelClockGettime(id, &s1[id]);
  off = 0;
  for (int id : ids) {
    double ms = (s1[id].tv_sec - s0[id].tv_sec) * 1e3 + (s1[id].tv_nsec - s0[id].tv_nsec) / 1e6;
    off += std::snprintf(buf + off, sizeof(buf) - off, "id%d %.0f  ", id, ms);
  }
  say("m.clock     wall %.0f ms: %s  <- predecessor: 1 = CLOCK_VIRTUAL (user cpu), 4 = MONOTONIC",
      counter_ms(c0, c1), buf);

  // --- signals: stack_t field order and SS_DISABLE, read back from the kernel raw --------------
  alignas(16) static unsigned char alt[65536];
  uint64_t ss[3] = {reinterpret_cast<uint64_t>(alt), sizeof(alt), 0};   // FreeBSD order: sp, size, flags
  uint64_t old[3] = {0xAAAAAAAAAAAAAAAAull, 0xAAAAAAAAAAAAAAAAull, 0xAAAAAAAAAAAAAAAAull};
  int r1 = orbsdk_raw_sigaltstack(ss, nullptr);
  int r2 = orbsdk_raw_sigaltstack(nullptr, old);
  say("m.stack_t   set rc %d, readback rc %d: [0]=%s [8]=%#llx [16]=%#llx   <- FreeBSD order puts sp, size, flags",
      r1, r2, old[0] == ss[0] ? "our sp" : "OTHER", (unsigned long long)old[1], (unsigned long long)old[2]);
  uint64_t dis[3] = {0, 0, 4};
  uint64_t old2[3] = {0, 0, 0};
  int r3 = orbsdk_raw_sigaltstack(dis, nullptr);
  int r4 = orbsdk_raw_sigaltstack(nullptr, old2);
  say("m.ss_disable set flags=4 rc %d, readback rc %d flags %#llx   <- predecessor: SS_DISABLE is 4 (Linux 2)",
      r3, r4, (unsigned long long)old2[2]);

  // --- SA_SIGINFO: does the header's value deliver siginfo? ---------------------------------
  struct sigaction sa{};
  sa.sa_sigaction = on_usr1;
  sa.sa_flags = SA_SIGINFO;
  int rs = sigaction(SIGUSR1, &sa, nullptr);
  raise(SIGUSR1);
  say("m.siginfo   SA_SIGINFO=%#x, sigaction rc %d, handler %s   <- predecessor: 0x40 (Linux 4)",
      (unsigned)SA_SIGINFO, rs, g_si_ok == 1 ? "got siginfo" : g_si_ok == -1 ? "got NO siginfo" : "never ran");

  // --- mmap flags, raw: FreeBSD's MAP_PRIVATE|MAP_ANON against Linux's -------------------------
  void* p = nullptr;
  int rb = sceKernelMmap(nullptr, 65536, 3, 0x1002, -1, 0, &p);
  bool wr = false;
  if (rb == 0 && p) { static_cast<volatile char*>(p)[0] = 1; wr = true; }
  void* q = nullptr;
  int rl = sceKernelMmap(nullptr, 65536, 3, 0x22, -1, 0, &q);
  say("m.mmap      prot 3 flags 0x1002: rc %#x %s; Linux flags 0x22: rc %#x   <- predecessor: 0x1002 is right",
      (unsigned)rb, wr ? "writable" : "not writable", (unsigned)rl);
  if (rl == 0 && q) sceKernelMunmap(q, 65536);

  // --- page granularity, by behaviour: what mprotect accepts ----------------------------------
  // musl's getpagesize is a compile-time constant from its own headers, not a measurement, so the
  // kernel is asked through what it refuses.
  if (rb == 0 && p) {
    char* c = static_cast<char*>(p);
    int m4  = sceKernelMprotect(c + 4096,  4096,  1);
    int m16 = sceKernelMprotect(c + 16384, 16384, 1);
    say("m.page      mprotect at +4K len 4K rc %#x, at +16K len 16K rc %#x; getpagesize() says %d, sysconf %ld   <- ORB-31",
        (unsigned)m4, (unsigned)m16, getpagesize(), sysconf(_SC_PAGESIZE));
    sceKernelMunmap(p, 65536);
  }
}

/* 4. The four pthread attribute types musl declares smaller than Sony writes. A thread that starts
 *    and returns proves the sizes are at least not fatal; the default stack is the measured 64 KiB
 *    policy the overlay raises. */
void check_threads() {
  say("sizes       mutexattr %zu condattr %zu barrierattr %zu spinlock %zu   <- want >= 8",
      sizeof(pthread_mutexattr_t), sizeof(pthread_condattr_t), sizeof(pthread_barrierattr_t),
      sizeof(pthread_spinlock_t));

  size_t stack = 0;
  pthread_attr_t at;
  if (pthread_attr_init(&at) == 0) {
    pthread_attr_getstacksize(&at, &stack);
    pthread_attr_destroy(&at);
  }
  say("stack       a fresh attr reports %zu", stack);

  std::atomic<int> ran{0};
  std::thread t([&] { ran = 1; });
  t.join();
  say("thread      %s", ran == 1 ? "started and joined" : "DID NOT RUN");
}

/* 8. Page granularity, decisively. mprotect returning 0 on a 4 KiB range proves nothing on a FreeBSD
 *    kernel, which rounds an unaligned range out to whole pages instead of refusing it. So: protect
 *    [+4K, +8K) read-only and write at +8K. With 4 KiB pages +8K is a different page and the write
 *    succeeds. With 16 KiB pages +8K shares a page with +4K, the range was rounded to [0, 16K), and
 *    the write faults. Runs LAST, after "done", so a fault costs no other result — and a SIGSEGV
 *    here, immediately after "page probe", IS the answer: 16 KiB. */
#ifdef G1_PAGE_PROBE
void page_granularity_last() {
  void* p = nullptr;
  if (sceKernelMmap(nullptr, 65536, 3, 0x1002, -1, 0, &p) != 0 || !p) {
    say("page        could not map a probe region; page granularity not measured");
    return;
  }
  char* c = static_cast<char*>(p);
  int r = sceKernelMprotect(c + 4096, 4096, 1);
  say("page probe  mprotect [+4K,+8K) read-only rc %#x; now writing at +8K — a fault right after this line means 16 KiB pages", (unsigned)r);
  static_cast<volatile char*>(p)[8192] = 1;
}
#endif

} // namespace

// libc++'s wide streams go through fputwc, fgetwc and ungetwc. The SDK's are 16-bit (ORB-42.2); the
// sysroot's are orbis_wchar32.c's. A character outside the BMP, through a FILE in memory.
static void check_wide_stdio() {
  char buf[64] = {};
  std::FILE* f = fmemopen(buf, sizeof buf, "w+");
  if (!f) { say("wide        fmemopen failed errno %d", errno); return; }
  const wchar_t text[] = {L'a', 0xE9, 0x20AC, 0x1F600};
  int put = 0;
  for (wchar_t c : text) put += std::fputwc(c, f) == static_cast<wint_t>(c);
  const long bytes = std::ftell(f);
  std::rewind(f);
  unsigned got[4] = {};
  for (unsigned& g : got) g = static_cast<unsigned>(std::fgetwc(f));
  const bool back = std::ungetwc(got[3], f) == got[3] && static_cast<unsigned>(std::fgetwc(f)) == got[3];
  std::fclose(f);
  say("wide        fputwc %d/4, %ld bytes; fgetwc U+%X U+%X U+%X U+%X; ungetwc %s   <- want 4/4, 10, U+61 U+E9 U+20AC U+1F600, ok",
      put, bytes, got[0], got[1], got[2], got[3], back ? "ok" : "FAILED");
}

// A .prx linked with orbsdk-module.pc (ORB-42.3.1, doc-15). The loader calls its DT_INIT, which runs
// the constructors (C +1, C++ +10); __orbsdk_module_init must not run them again; a C destructor
// writes into this program's memory when the loader calls DT_FINI on unload.
extern "C" int32_t sceKernelLoadStartModule(const char*, size_t, const void*, uint32_t, void*, void*);
extern "C" int32_t sceKernelStopUnloadModule(int32_t, size_t, const void*, uint32_t, void*, int32_t*);
extern "C" int32_t sceKernelDlsym(int32_t, const char*, void**);
static void check_module() {
  const int32_t h = sceKernelLoadStartModule("/app0/g1mod.prx", 0, nullptr, 0, nullptr, nullptr);
  if (h < 0) { say("module      load -> 0x%08x   <- want a handle", (unsigned)h); return; }
  void *inits = nullptr, *init = nullptr, *text = nullptr, *cxx = nullptr, *sink = nullptr;
  const int r = sceKernelDlsym(h, "g1mod_inits", &inits) | sceKernelDlsym(h, "__orbsdk_module_init", &init)
              | sceKernelDlsym(h, "g1mod_text", &text) | sceKernelDlsym(h, "g1mod_cxx", &cxx)
              | sceKernelDlsym(h, "g1mod_set_sink", &sink);
  if (r != 0 || !inits || !init || !text || !cxx || !sink) { say("module      dlsym failed rc %d", r); return; }
  const int by_loader = reinterpret_cast<int (*)()>(inits)();
  reinterpret_cast<int (*)()>(init)();
  const int after = reinterpret_cast<int (*)()>(inits)();
  char buf[64] = {};
  const int n = reinterpret_cast<int (*)(char*, int)>(cxx)(buf, sizeof buf);
  char ctext[32] = {};
  std::snprintf(ctext, sizeof ctext, "%s", reinterpret_cast<const char* (*)()>(text)());
  // Nothing in the module may be called after this: the unload unmaps it.
  static volatile int dtor_runs = 0;
  reinterpret_cast<void (*)(volatile int*)>(sink)(&dtor_runs);
  int32_t res = 0;
  const int ru = sceKernelStopUnloadModule(h, 0, nullptr, 0, nullptr, &res);
  say("module      ctors %d by the loader, %d after __orbsdk_module_init; C \"%s\"; C++ %d \"%s\"; unload rc 0x%x, dtor ran %d   <- want 11, 11, \"module says 42\", 26 \"constructed:alphabetagamma\", 0, 1",
      by_loader, after, ctext, n, buf, (unsigned)ru, dtor_runs);
}

// ORB-62: a module's thread-locals are the loader's to place, and whose DTV they land in decides
// whether that works. A DTV is per thread and built when the thread starts, so a module loaded after
// a thread exists has no slot in that thread's DTV and __tls_get_addr has to grow it - in libkernel's
// code, which this tree has only as a NID stub. The three cases that can differ are a thread started
// BEFORE the load, the loading thread, and a thread started after; and because RetroArch's frontend
// loads a core into a process whose threads are long since running, the first case is the one that
// matters and the one no host check can reach.
//
// Reported as three bitmasks from g1mod_tls_check: 1 the module's own thread-local round-trips,
// 2 malloc inside the module works (jemalloc reaches __je_tsd_tls through __tls_get_addr on every
// call), 4 snprintf works (the locale is two more thread-locals). 7 is a pass.
namespace {
struct TlsProbe {
  int (*fn)(unsigned long) = nullptr;   // the module's entry, set once it is loaded
  volatile int go = 0;                  // 0 wait, 1 call it, 2 stop
  volatile int got = -1;                // what it returned
  volatile int ran = 0;
};
TlsProbe g_probe;

void *tls_probe_thread(void *) {
  // Started before the module is loaded, so this thread's DTV predates it.
  while (g_probe.go == 0) usleep(1000);
  if (g_probe.go == 2) return nullptr;
  g_probe.got = g_probe.fn ? g_probe.fn(0xBEEF1234UL) : -2;
  g_probe.ran = 1;
  return nullptr;
}
}  // namespace

static void check_module_tls() {
  // ⚠ THE THREAD STARTS FIRST, BEFORE THE LOAD, AND THAT ORDER IS THE WHOLE POINT.
  pthread_t pre{};
  if (pthread_create(&pre, nullptr, tls_probe_thread, nullptr) != 0) {
    say("module.tls  pthread_create failed before the load");
    return;
  }
  const int32_t h = sceKernelLoadStartModule("/app0/g1mod.prx", 0, nullptr, 0, nullptr, nullptr);
  if (h < 0) {
    g_probe.go = 2; pthread_join(pre, nullptr);
    say("module.tls  load -> 0x%08x   <- want a handle", (unsigned)h);
    return;
  }
  void *chk = nullptr;
  if (sceKernelDlsym(h, "g1mod_tls_check", &chk) != 0 || !chk) {
    g_probe.go = 2; pthread_join(pre, nullptr);
    say("module.tls  dlsym g1mod_tls_check failed");
    return;
  }
  g_probe.fn = reinterpret_cast<int (*)(unsigned long)>(chk);

  // The loading thread: its DTV is also from before the load, but it is the thread that ran the
  // module's constructors, so the loader may have grown this one and not the other.
  const int in_main = g_probe.fn(0x11111111UL);

  // The thread that already existed.
  g_probe.go = 1;
  for (int i = 0; i < 3000 && !g_probe.ran; ++i) usleep(1000);
  pthread_join(pre, nullptr);
  const int in_pre = g_probe.ran ? g_probe.got : -3;

  // A thread started after the load, which is the case a DTV built from scratch covers.
  g_probe.ran = 0; g_probe.got = -1; g_probe.go = 1;
  pthread_t post{};
  int in_post = -4;
  if (pthread_create(&post, nullptr, tls_probe_thread, nullptr) == 0) {
    pthread_join(post, nullptr);
    in_post = g_probe.ran ? g_probe.got : -3;
  }

  int32_t res = 0;
  const int ru = sceKernelStopUnloadModule(h, 0, nullptr, 0, nullptr, &res);
  g_probe.fn = nullptr;
  say("module.tls  before-load thread %d/7, loading thread %d/7, after-load thread %d/7; "
      "unload rc 0x%x   <- want 7/7 three times; 1 the module's own __thread, 2 malloc through "
      "__je_tsd_tls, 4 snprintf through the locale",
      in_pre, in_main, in_post, (unsigned)ru);
}

// ORB-26 AC6: a .prx that imports from this executable. An eboot carried no export library at all
// before ORB-26, so nothing in a module could bind to the program that loaded it; hostexports.c
// publishes one function and one data object and module/g1probe.c imports both. Everything that can
// be known without the console is asserted in tests/orbis-elf/check.sh — what is left for the console
// is whether the loader binds at all, which is what this line reports.
static void check_host_exports() {
  const int32_t h = sceKernelLoadStartModule("/app0/g1probe.prx", 0, nullptr, 0, nullptr, nullptr);
  if (h < 0) {
    // The expected shape of a refusal: an unresolved import fails the load, so there is no call to
    // make and no symbol to read. The handle is the whole diagnosis.
    say("hostexport  load -> 0x%08x   <- want a handle; a negative value is the loader refusing to "
        "bind libg1smokehost to this eboot, and nothing below runs", (unsigned)h);
    return;
  }
  void* probe = nullptr;
  const int r = sceKernelDlsym(h, "g1probe_host", &probe);
  if (r != 0 || !probe) { say("hostexport  dlsym failed rc %d", r); return; }
  char buf[96] = {};
  const int ok = reinterpret_cast<int (*)(char*, int)>(probe)(buf, sizeof buf);
  int32_t res = 0;
  const int ru = sceKernelStopUnloadModule(h, 0, nullptr, 0, nullptr, &res);
  say("hostexport  bound %d/3 (%s); %s; unload rc 0x%x   <- want 3/3, add(40,2)=0x5a5a2a "
      "datum=0xbadf00d, 0",
      ok, ok == 3 ? "function and object" : ok == 1 ? "function only, OBJECT UNBOUND"
          : ok == 2 ? "object only, FUNCTION UNBOUND" : "NEITHER", buf, (unsigned)ru);
}

// A libc that stats a file and reads the size itself, then maps that many bytes (ORB-45, doc-6): the
// size must be the file's, not the kernel's st_blocks at the offset a wider struct stat would use.
// This was musl's internal __map_file until ORB-58; it is the same question asked of any reader.
void check_stat_readers() {
  const char* path = "/data/orbsdk-g1-map.bin";
  if (FILE* f = std::fopen(path, "wb")) { for (int i = 0; i < 5000; ++i) std::fputc('a' + i % 26, f); std::fclose(f); }
  size_t mapped = 0;
  const unsigned char* m = nullptr;
  if (const int fd = open(path, O_RDONLY); fd >= 0) {
    struct stat st = {};
    if (fstat(fd, &st) == 0) {
      mapped = static_cast<size_t>(st.st_size);
      void* p = mmap(nullptr, mapped, PROT_READ, MAP_SHARED, fd, 0);
      if (p != MAP_FAILED) m = static_cast<const unsigned char*>(p);
    }
    close(fd);
  }
  const bool bytes = m && m[0] == 'a' && m[4999] == char('a' + 4999 % 26);
  if (m) munmap(const_cast<unsigned char*>(m), mapped);
  char real[PATH_MAX] = {};
  errno = 0;
  const char* r = realpath(path, real);
  const int rerr = errno;
  // And the missing-file half, which is the other thing a caller branches on (ORB-49).
  char gone[PATH_MAX] = {};
  errno = 0;
  const char* rg = realpath("/data/orbsdk-g1-no-such-file.bin", gone);
  const int gerr = errno;
  glob_t g = {};
  const int grc = glob("/data/orbsdk-g1-*.bin", 0, nullptr, &g);
  const size_t gn = grc == 0 ? g.gl_pathc : 0;
  if (grc == 0) globfree(&g);
  say("stat_rd     fstat size %zu, bytes %s; realpath %s (errno %d), missing one %s (errno %d); glob rc %d, %zu match(es)   <- want 5000, ok, /data/orbsdk-g1-map.bin, NULL with errno 2 (ENOENT), rc 0 and >= 2",
      mapped, bytes ? "ok" : "BAD", r ? r : "NULL", r ? 0 : rerr, rg ? rg : "NULL", rg ? 0 : gerr, grc, gn);
}

// A thread with the smallest stack the header allows must start (ORB-44: the SDK said 2048, the
// kernel's minimum is 16384).
void check_stack_min() {
  pthread_attr_t a;
  pthread_attr_init(&a);
  const int set = pthread_attr_setstacksize(&a, PTHREAD_STACK_MIN);
  pthread_t t;
  static std::atomic<int> ran{0};
  const int create = pthread_create(&t, &a, [](void*) -> void* { ran = 1; return nullptr; }, nullptr);
  if (create == 0) pthread_join(t, nullptr);
  pthread_attr_destroy(&a);
  say("stack_min   PTHREAD_STACK_MIN %d: setstacksize rc %d, create rc %d, ran %d   <- want 16384, 0, 0, 1",
      int(PTHREAD_STACK_MIN), set, create, ran.load());
}

// std::random_device reaches arc4random, which liborbis defines over sceRandomGetRandomNumber (ORB-32).
void check_random() {
  std::random_device rd;
  const unsigned a = rd(), b = rd(), c = rd(), d = rd();
  uint32_t hits[6] = {};
  for (int i = 0; i < 6000; ++i) ++hits[arc4random_uniform(6)];
  const bool spread = std::all_of(std::begin(hits), std::end(hits), [](uint32_t h) { return h > 800 && h < 1200; });
  say("random      random_device %08x %08x %08x %08x; uniform(6) %u %u %u %u %u %u   <- want 4 different values, each count 800..1200 (%s)",
      a, b, c, d, hits[0], hits[1], hits[2], hits[3], hits[4], hits[5],
      (a != b && b != c && c != d && a != c && spread) ? "ok" : "BAD");
}

// ORB-36: what the loader passed, and the process parameters as the kernel reports them.
static void check_crt(int argc, char** argv, size_t flex_at_main) {
  const unsigned char* pp = static_cast<const unsigned char*>(sceKernelGetProcParam());
  uint64_t size = 0, sdk = 0; uint32_t magic = 0; const unsigned char* libc = nullptr;
  if (pp) { std::memcpy(&size, pp, 8); std::memcpy(&magic, pp + 8, 4); std::memcpy(&sdk, pp + 0x10, 8); std::memcpy(&libc, pp + 0x38, 8); }
  const size_t* heap = nullptr; const unsigned* ext = nullptr; const void* mrep = nullptr;
  if (libc) { std::memcpy(&heap, libc + 0x10, 8); std::memcpy(&ext, libc + 0x20, 8); std::memcpy(&mrep, libc + 0x30, 8); }
  say("crt         argc %d argv[0] \"%s\" progname \"%s\"; ctor runs %d; procparam %s size 0x%llx magic %.4s sdk 0x%llx   <- want argc >= 1, ctor runs 1, found size 0x50 magic ORBI",
      argc, argc > 0 && argv[0] ? argv[0] : "(null)", __progname ? __progname : "(null)", g_crt_ctor_runs,
      pp ? "found" : "NULL", (unsigned long long)size, reinterpret_cast<const char*>(&magic), (unsigned long long)sdk);
  if (const long* ap = __orbsdk_entry_ap) {
    const char* a0 = reinterpret_cast<const char*>(ap[1]);
    char s0[17] = {};
    if (a0) for (int i = 0; i < 16 && a0[i]; ++i) s0[i] = (a0[i] >= 0x20 && a0[i] < 0x7f) ? a0[i] : '?';
    say("crt.entry   ap %p: %016lx %016lx %016lx %016lx %016lx; ap[1] -> \"%s\"   <- report (argc, argv[0], argv[1], ...)",
        static_cast<const void*>(ap), ap[0], ap[1], ap[2], ap[3], ap[4], s0);
  }
  char hs[32] = "null";
  if (heap) std::snprintf(hs, sizeof hs, "0x%zx", *heap);
  say("crt.libc    libc param %s; heap size %s, extended %s, malloc replace %s; flexible free at main %zu MiB   <- report",
      libc ? "present" : "null", hs, ext ? (*ext ? "1" : "0") : "null", mrep ? "present" : "null", flex_at_main >> 20);
}

int main(int argc, char** argv) {
  size_t flex_at_main = 0;
  sceKernelAvailableFlexibleMemorySize(&flex_at_main);
#ifndef G1_VARIANT
#  define G1_VARIANT "overlay complete"
#endif
  /* The variant is compiled in so a klog pasted out of context still says which build produced it. */
  say("orbsdk G1 smoke, libc++ %d, variant: %s", _LIBCPP_VERSION, G1_VARIANT);
  check_crt(argc, argv, flex_at_main);
  say("concepts    compiled; twice(21) = %d   <- want 42", twice(21));

  std::vector<std::string> v{"gamma", "alpha", "beta"};
  std::sort(v.begin(), v.end());
  say("algorithm   %s %s %s   <- want alpha beta gamma", v[0].c_str(), v[1].c_str(), v[2].c_str());

  say("init_prio   prioritised ctor ran %s (at %d), plain at %d   <- want ran, 1, 2",
      g_prio_ctor.at ? "yes" : "NO", g_prio_ctor.at, g_plain_ctor.at);
  std::cout << "cout        std::cout works   <- want this line" << std::endl;
  check_wide_stdio();
  check_random();
  check_stack_min();
  check_stat_readers();
  check_module();
  check_module_tls();
  check_host_exports();
  check_condition_variable();
  check_filesystem();
#if !defined(G1_NO_NLINK_CODE) && !defined(G1_SKIP_NLINK_CALL)
  check_nlink();
#endif
  check_stat_family();
  check_threads();
  measure_predecessor_numbers();
  measure_kernel_structs();
  check_signal_fix();

  say("done");
#ifdef G1_DMEM_PROBE
  direct_memory_probe_last();
#endif
#ifdef G1_ABORT_PROBE
  abort_probe_last();
#endif
#ifdef G1_SIGBUS_PROBE
  sigbus_probe_last();
#endif
#ifdef G1_PAGE_PROBE
  page_granularity_last();
  say("page        no fault: the write 4 KiB past a 4 KiB read-only range succeeded, so mprotect works at 4 KiB");
#endif
  return 0;
}

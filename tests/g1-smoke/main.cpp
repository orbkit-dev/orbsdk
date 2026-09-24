/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Gate G1 on hardware: does a C++ runtime we built ourselves behave where the SDK's prebuilt one
 * did not? It began as four questions, each one the reason a piece of machinery existed in the
 * predecessor overlay (see ORB-1), and has grown well past that as later tasks added probes; the
 * numbered blocks below are the current list and are the thing to count, not the four.
 *
 * This REPORTS rather than asserts. One run has to answer all of them, because each round trip to
 * the console costs a person getting up. A test that stops at the first failure would answer one.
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
#include <setjmp.h>   // ORB-63: siglongjmp out of a deliberate fault
#include <ctime>
#include <sys/mman.h>
#include <string>
#include <thread>
#include <vector>

#include <cerrno>
#include <cstddef>
#include <cstdarg>
#include <cstdint>
#include <dirent.h>   // ORB-75: getdirentries, to read what the kernel writes into a dirent buffer
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

/* The layout this binary is compiled with must be the kernel's, or a passing file_size proves
 * nothing: it could be the overlay's interposer reading the raw buffer. These are the offsets in
 * abi/orbis_abi.h under [KERNEL], and they fail the compile rather than the run. */
static_assert(sizeof(mode_t) == 2, "mode_t is not 16-bit: the sysroot's sys/_types.h is not in effect");
static_assert(offsetof(struct stat, st_nlink) == 0x0a, "st_nlink is not where the kernel writes it");
static_assert(offsetof(struct stat, st_size) == 0x48, "st_size is not where the kernel writes it");


/* Kernel entry points, called directly. liborbis-compat interposes clock_gettime and
 * pthread_create (verified 2026-09-23), so measuring through those would measure the interposer
 * rather than the kernel. It does NOT interpose mmap - that one is taken raw because this probe
 * wants the kernel's own flag values, not <sys/mman.h>'s. */
extern "C" {
int32_t  sceKernelClockGettime(int32_t clockId, struct timespec* tp);
uint64_t sceKernelGetProcessTimeCounter(void);
uint64_t sceKernelGetProcessTimeCounterFrequency(void);
int32_t  sceKernelMmap(void* addr, size_t len, int prot, int flags, int fd, off_t off, void** res);
int32_t  sceKernelMunmap(void* addr, size_t len);
int32_t  sceKernelMprotect(const void* addr, size_t len, int prot);
int32_t  sceKernelUsleep(uint32_t usec);
/* libkernel's sigaltstack. libc.a defines only _sigaltstack and nothing defines the plain name, so
 * this resolves to the kernel's own, which takes FreeBSD's stack_t. (It used to dodge an overlay
 * sigaltstack macro as well; no such macro exists in the sysroot any more.) */
int orbsdk_raw_sigaltstack(const void* ss, void* old) __asm__("sigaltstack");
}

void measure_kernel_structs(); /* measure_structs.cpp */
void measure_sce_structs();    /* measure_sce.cpp, ORB-88 */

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
/* ORB-91: the firmware, read rather than written down. Declared here like every other sce call in
 * this file rather than by including <orbis/libkernel.h>, which is the predecessor's header (ORB-79.2).
 * ⚠ THE LAYOUT IS THE PREDECESSOR'S CLAIM AND IS NOT MEASURED: Size at 0, a 0x1C string at 8, a
 * packed uint32 after it, 0x28 total. Size is an in-parameter, so a wrong sizeof here is a wrong
 * argument. The stamp therefore reports the return code and how much of the buffer was actually
 * written, and says UNKNOWN rather than printing a version it cannot vouch for. */
struct OrbsdkSwVersion {
  size_t   size;
  char     text[0x1C];
  uint32_t value;
};
static_assert(sizeof(OrbsdkSwVersion) == 0x28, "the predecessor header claims 0x28");
extern "C" int32_t sceKernelGetSystemSwVersion(OrbsdkSwVersion*);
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

/* ORB-91: which build wrote this log. Printed before anything else, because a log that cannot be
 * attributed is worth much less than it looks.
 *
 * ⚠ THIS EXISTS BECAUSE ATTRIBUTION WAS ONCE DONE BY ARCHAEOLOGY. Three console runs in one raw klog
 * had to be tied to builds by bracketing run times against commit times and matching each commit's
 * probe set against what the run printed. It happened to work, and it is not a method: two runs from
 * one commit, or two commits whose probes did not change, are indistinguishable by it.
 *
 * ⚠ AND THE ORDER INSIDE IS LOAD-BEARING. The compile-time line goes out FIRST and cannot fail; the
 * firmware needs a call into libkernel. Any sce call can end a run instantly with
 * PRX_NOT_RESOLVED_FUNCTION, which is a proxied exception no signal handler catches, so a run that
 * died on the firmware read still leaves its commit and package in the log. Reversing these two lines
 * would throw away exactly the information this function is for. */
void stamp_provenance() {
#ifndef G1_COMMIT
#  define G1_COMMIT "unknown"
#endif
#ifndef G1_PKG_NAME
#  define G1_PKG_NAME "unknown"
#endif
#ifndef G1_TITLE_ID
#  define G1_TITLE_ID "unknown"
#endif
  say("stamp    commit %s   package %s   title %s", G1_COMMIT, G1_PKG_NAME, G1_TITLE_ID);

  /* The buffer is pre-filled so the report can say how much was written rather than assuming the
   * predecessor's 0x28 is right. `size` is an in-parameter: Sony's convention is that the caller
   * states the size it can accept. */
  OrbsdkSwVersion v;
  memset(&v, 0xAA, sizeof v);
  v.size = sizeof v;
  const int32_t rc = sceKernelGetSystemSwVersion(&v);
  if (rc != 0) {
    say("stamp    firmware UNKNOWN: sceKernelGetSystemSwVersion rc 0x%08x"
        "   <- the version is not reported rather than guessed", rc);
    return;
  }
  /* The string may not be terminated if the layout claim is wrong, so it is bounded and copied out. */
  char text[sizeof v.text + 1];
  memcpy(text, v.text, sizeof v.text);
  text[sizeof v.text] = '\0';
  for (char& c : text)
    if (c != '\0' && (c < 0x20 || c > 0x7e)) c = '.';
  /* ⚠ THIS LINE USED TO PRINT A BYTE COUNT AND IT WAS READ AS A MEASUREMENT. It said how many of the
   * 40 bytes were still 0xAA, which was zero, and that was reported as "the call writes all 40". It
   * does not follow: `size` is set above, so bytes 0..7 read as not-0xAA whether the call touched them
   * or not, and one fill cannot see a byte written with the fill value. The count is gone rather than
   * corrected, because a number on an attribution line gets quoted as a measurement no matter what the
   * comment beside it says. measure_sce.cpp's sce.swver, sce.swversz and sce.swverbig measure it, and
   * ORB-93 records what they found. */
  say("stamp    firmware %s (0x%08x), rc 0   <- reported, not measured; the extent and the layout are"
      " sce.swver's job", text, v.value);
}

/* 1. C++20. libc++ 11's <concepts> is a synopsis-only stub, which is the whole reason OpenGothic
 *    carries ps4/cxx20shim/. If this file compiled at all, this already passed. */
template <std::integral T>
T twice(T v) {
  return v * 2;
}

/* 2. std::condition_variable::wait_for. The SDK's prebuilt libc++ 11 compared the pthread return
 *    against Linux's ETIMEDOUT 110; this kernel returns FreeBSD's 60, so every timeout threw
 *    instead of returning cv_status::timeout, and orbis-compat rebuilt condition_variable to fix
 *    it. The sysroot's libc++ 22 is built from source against these headers and compares against
 *    60 itself, so this is now a regression test rather than a workaround's witness (ORB-39). */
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

  // ⚠ DOES st_atime ADVANCE ON A READ? A least-recently-used policy is only least-recently-USED if it
  // does. Mesa's shader cache evicts by sb.st_atime (disk_cache_os.c, choose_lru_file_matching), and
  // ORB-81 made that call reachable again; if atime never moves, the eviction order is arbitrary rather
  // than wrong, which is worth knowing before anyone tunes a cache size against it. doc-5 records that
  // st_dev, st_ino and st_nlink come back 0 on /data, so a field being written is not a given here.
  //
  // The sleep is a second and change because these timestamps have one-second granularity: without it a
  // read in the same second as the write proves nothing either way.
  {
    struct stat a{}, b{};
    const bool s1 = ::stat(path, &a) == 0;
    sceKernelUsleep(1100 * 1000);
    int rfd = ::open(path, O_RDONLY);
    char one = 0;
    const bool didread = rfd >= 0 && read(rfd, &one, 1) == 1;
    if (rfd >= 0) close(rfd);
    const bool s2 = ::stat(path, &b) == 0;
    say("stat.atime  before a=%lld m=%lld c=%lld; after a read (%s) a=%lld m=%lld c=%lld; atime moved %s"
        "   <- want atime to advance. If it does not, mesa's cache evicts in write order, not use order"
        " (ORB-81)",
        (long long)a.st_atime, (long long)a.st_mtime, (long long)a.st_ctime,
        (s1 && didread && s2) ? "ok" : "PROBE FAILED",
        (long long)b.st_atime, (long long)b.st_mtime, (long long)b.st_ctime,
        (s1 && s2 && b.st_atime > a.st_atime) ? "yes" : "NO");
  }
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

/* 6. The stat family beyond stat(). The predecessor's stat interposer anchored relative paths for
 *    stat the way orbis_paths.o anchors them for open, and supplied lstat. ⚠ THE TWO ARE NOT IN THE
 *    SAME STATE NOW, and the line below used to say they were: lstat is libkernel's, overridden by
 *    liborbis-compat's orbis_paths.o (a real function in the linked image), while fstatat is the
 *    ENOSYS stub - syscalls.tab marks it `enosys` and nothing overrides it. Verified 2026-09-23. Removing it without replacing those broke OpenGothic's load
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
  say("lstat       rc %d errno %d size %lld   <- want rc 0, size 4096 (orbis_paths.o's override)",
      rl, rl ? errno : 0, (long long)ls.st_size);

  // fstatat is `enosys` in syscalls.tab and disassembles to `jmp __orbsdk_enosys`, so rc -1 errno 78
  // is what it IS, not what it should be, and the probe now says so rather than asking a question it
  // cannot pass (ORB-67).
  //
  // ⚠ AND THIS IS A LIVE DEFECT, NOT A COSMETIC ONE. Mesa's shader cache calls
  // fstatat(dirfd(dir), d_name, &sb, 0) in disk_cache_os.c's choose_lru_file_matching, with a REAL
  // directory fd; the object is compiled, the symbol is in libgallium and libEGL, and in
  // retroarch_orbis.elf it resolves to the ENOSYS stub. So the cache's LRU eviction finds nothing to
  // evict, on every run, silently. libc++'s std::filesystem also references fchmodat, unlinkat and
  // utimensat, all three enosys.
  //
  // Which is why the second line below matters more than the first. libkernel exports exactly ONE
  // dirfd-taking primitive, _openat (NID bGVEgWXy6dg, syscalls.tab: openat thunk _openat), and nothing
  // in this tree has ever measured whether it honours the dirfd. If it does, fstatat can be
  // openat+fstat+close and mesa's call site works; if it does not, no implementation is possible for a
  // real dirfd and the answer is a patch to the callers. That is the fact the run is for.
  struct stat fa{};
  int rf = ::fstatat(AT_FDCWD, rel, &fa, 0);
  say("fstatat     AT_FDCWD rel rc %d errno %d   <- want rc -1 errno 78 (ENOSYS): it is the stub, and"
      " mesa's shader cache calls it with a real dirfd (ORB-67)", rf, rf ? errno : 0);

  // Does _openat honour a directory fd? The whole of option B in ORB-67 turns on this one answer.
  {
    (void)::mkdir("/data/orbsdk-g1-at", 0755);
    int mk = open("/data/orbsdk-g1-at/inner.bin", O_CREAT | O_WRONLY | O_TRUNC, 0644);
    if (mk >= 0) { char b[7] = {}; (void)!write(mk, b, sizeof b); close(mk); }
    int dfd = ::open("/data/orbsdk-g1-at", O_RDONLY);
    int at = dfd >= 0 ? ::openat(dfd, "inner.bin", O_RDONLY) : -1;
    int ea = at < 0 ? errno : 0;
    struct stat as{};
    int rs2 = at >= 0 ? ::fstat(at, &as) : -1;
    if (at >= 0) close(at);
    // A dirfd that is ignored rather than honoured would still find the name if the kernel fell back
    // to the anchor root, so the control is the same name opened from a dirfd for a DIFFERENT
    // directory: it must fail.
    int wrongdir = ::open("/data", O_RDONLY);
    int bad = wrongdir >= 0 ? ::openat(wrongdir, "inner.bin", O_RDONLY) : -1;
    if (bad >= 0) close(bad);
    if (wrongdir >= 0) close(wrongdir);
    if (dfd >= 0) close(dfd);
    // Measured 2026-09-23: dir fd 14, openat rc -1 errno 1 (EPERM). So libkernel's _openat refuses a
    // real dirfd outright, the same shape lstat had before ORB-58 routed it through sceKernelStat. The
    // absolute-path case below is the remaining unknown: it separates "refuses a dirfd" from "refuses a
    // relative path", which is what open() already does with EINVAL.
    int abs_at = dfd >= 0 ? ::openat(dfd, "/data/orbsdk-g1-at/inner.bin", O_RDONLY) : -1;
    int eabs = abs_at < 0 ? errno : 0;
    if (abs_at >= 0) close(abs_at);
    say("openat dir  dir fd %d, openat(rel) rc %d errno %d, fstat rc %d size %lld; same name from /data rc %d;"
        " openat(absolute) rc %d errno %d"
        "   <- measured: relative gives EPERM (1), so fstatat cannot be openat+fstat for a real dirfd"
        " (ORB-67). The absolute case tells apart 'refuses a dirfd' from 'refuses a relative path'",
        dfd, at, ea, rs2, (long long)as.st_size, bad, abs_at, eabs);
  }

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

  // ⚠ THE FOUR std::filesystem ENTRY POINTS BUILT ON *at CALLS THIS CONSOLE REFUSES. ORB-82.
  //
  // Each of these reached one of openat, unlinkat, fchmodat or utimensat, and all four were
  // unavailable: openat answers EPERM for every path through a real dirfd (the probe above), and the
  // other three are `enosys` entries in runtime/libc/sys/syscalls.tab. Two answers were built:
  // libc++ is now compiled with -DREMOVE_ALL_USE_DIRECTORY_ITERATOR, so remove_all walks with the
  // directory_iterator above instead of openat/unlinkat, and orbis_paths.cpp implements fchmodat and
  // utimensat restricted to AT_FDCWD, on top of chmod and utimes.
  //
  // MEASURED 2026-09-23 and all three work: mode 0400, time delta 0 s, 3 entries removed, no error
  // (g1smoke-ORBS00007-fs82-2154-20260923). The question this answered was whether libkernel's chmod
  // and utimes work at all — they are EXPORTS rather than enosys entries, but so is openat, which
  // refuses every path. An export is not a working call here; these two are.
  //
  // These stay as reported results rather than assertions, because they are the regression guard for
  // a define and two overrides that a libc++ bump could silently undo: if a future libc++ stops
  // honouring REMOVE_ALL_USE_DIRECTORY_ITERATOR, `fs rmall` is where it shows.
  {
    const std::filesystem::path base = "/data/orbsdk-g1-fs";
    std::error_code pec, tec, rec, rmec;
    std::filesystem::remove_all(base, rmec);  // from a previous run; its result is not the measurement
    std::filesystem::create_directories(base / "sub", rmec);
    { int fd = open("/data/orbsdk-g1-fs/sub/leaf.bin", O_CREAT | O_WRONLY | O_TRUNC, 0644);
      if (fd >= 0) { (void)!write(fd, "x", 1); close(fd); } }

    // permissions() -> fchmodat(AT_FDCWD, ...). Read back with stat, because a chmod that returns 0
    // and changes nothing would otherwise read as success.
    std::filesystem::permissions(base / "sub/leaf.bin", std::filesystem::perms::owner_read, pec);
    struct stat pst {};
    int prc = ::stat("/data/orbsdk-g1-fs/sub/leaf.bin", &pst);

    // last_write_time(p, t) -> utimensat(AT_FDCWD, ...). Set a value far from now so that a
    // no-op cannot be mistaken for success, then read it back.
    const auto want = std::filesystem::file_time_type{} + std::chrono::seconds(1000000000);
    std::filesystem::last_write_time(base / "sub/leaf.bin", want, tec);
    const auto got = std::filesystem::last_write_time(base / "sub/leaf.bin", rec);
    const long long dsec = tec || rec ? -1
        : (long long)std::chrono::duration_cast<std::chrono::seconds>(got - want).count();

    // remove_all() over a tree two levels deep, which is what needed openat before the define.
    std::error_code aec;
    const auto removed = std::filesystem::remove_all(base, aec);

    say("fs perms    permissions rc %s, mode now 0%o (stat rc %d)   <- want no error and 0400;"
        " ENOSYS means the fchmodat override is not linked, EPERM or EINVAL means libkernel's chmod"
        " refused the path (ORB-82)",
        pec ? pec.message().c_str() : "ok", (unsigned)(pst.st_mode & 07777), prc);
    say("fs time     last_write_time set %s, read %s, delta %lld s   <- want no error and 0;"
        " a delta of exactly the current time means utimes ignored the value (ORB-82)",
        tec ? tec.message().c_str() : "ok", rec ? rec.message().c_str() : "ok", dsec);
    say("fs rmall    remove_all removed %llu, error %s   <- want 3 (dir, sub, leaf) and none;"
        " this is the path -DREMOVE_ALL_USE_DIRECTORY_ITERATOR selects, so an error here is the"
        " directory_iterator walk failing, not openat (ORB-82)",
        (unsigned long long)removed, aec ? aec.message().c_str() : "none");
  }

  // ⚠ WHAT THE KERNEL WRITES INTO A dirent BUFFER. struct dirent is a kernel boundary exactly as
  // struct stat is — getdirentries is libkernel's in runtime/libc/sys/syscalls.tab, so the kernel
  // fills these records itself — and until ORB-75 nothing checked its layout at all, although
  // decision-3's reasoning names dirent beside stat as what the FreeBSD 12 inode change reshaped.
  // abi/orbis_abi.h now asserts the header's shape; this measures the other side.
  //
  // The discriminator is d_namlen against the length of the name read at offset 8. Under FreeBSD 12's
  // layout the name would start at 24 and d_namlen would be read from a pad byte, so the two cannot
  // agree by accident. The buffer is pre-filled with 0xAA so an unwritten byte shows as 0xaa.
  {
    unsigned char raw[512];
    std::memset(raw, 0xAA, sizeof raw);
    long basep = 0;
    int dfd = ::open(dir, O_RDONLY);
    int got = -1;
    if (dfd >= 0) {
      got = (int)::getdirentries(dfd, reinterpret_cast<char*>(raw), sizeof raw, &basep);
      ::close(dfd);
    }
    char hex[3 * 24 + 1] = {};
    for (int i = 0; i < 24; ++i) std::snprintf(hex + 3 * i, 4, "%02x ", raw[i]);
    say("raw dirent  getdirentries rc %d (fd %s), first 24 bytes: %s", got, dfd >= 0 ? "ok" : "FAILED", hex);

    int rec = 0, agree = 0, off = 0;
    while (got > 0 && off + 8 <= got && rec < 4) {
      std::uint32_t fileno_ = 0;
      std::uint16_t reclen = 0;
      std::memcpy(&fileno_, raw + off + 0, 4);
      std::memcpy(&reclen, raw + off + 4, 2);
      const unsigned type = raw[off + 6], namlen = raw[off + 7];
      if (reclen < 8 || off + reclen > got) {
        say("raw dirent  record %d at %d has reclen %u, which does not fit — layout mismatch", rec, off, reclen);
        break;
      }
      char name[256] = {};
      const unsigned copy = namlen < sizeof name - 1 ? namlen : sizeof name - 1;
      std::memcpy(name, raw + off + 8, copy);
      const bool ok = std::strlen(name) == namlen;
      if (ok) ++agree;
      say("raw dirent  [%d] @%d fileno %u reclen %u type %u namlen %u name \"%s\" (%s)",
          rec, off, fileno_, reclen, type, namlen, name, ok ? "namlen agrees" : "NAMLEN DISAGREES");
      off += reclen;
      ++rec;
    }
    say("raw dirent  %d records read, %d with d_namlen == strlen(d_name)   <- want both >= 1 and equal;"
        " unequal means the header is not the kernel's dirent (ORB-75)", rec, agree);
  }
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
  // getpagesize() is a compile-time constant out of the headers, not a measurement - true of musl
  // then and of the sysroot's PAGE_SIZE now - so the kernel is asked through what it refuses.
  // ORB-31 is where the answer was written down.
  if (rb == 0 && p) {
    char* c = static_cast<char*>(p);
    int m4  = sceKernelMprotect(c + 4096,  4096,  1);
    int m16 = sceKernelMprotect(c + 16384, 16384, 1);
    say("m.page      mprotect at +4K len 4K rc %#x, at +16K len 16K rc %#x; getpagesize() says %d, sysconf %ld   <- ORB-31",
        (unsigned)m4, (unsigned)m16, getpagesize(), sysconf(_SC_PAGESIZE));
    sceKernelMunmap(p, 65536);
  }

  // ⚠ THIS LINE IS EVIDENCE THAT sysctl WORKS, which docs/survey-2026-09-20.md denies flatly.
  // Measured 2026-09-23: 8 and 8 on an eight-core console. FreeBSD's sysconf tries
  // _elf_aux_info(AT_NCPUS) first and falls through to sysctl(CTL_HW, HW_NCPU); the aux path cannot be
  // what answered, because __elf_aux_vector is never set here - orbsdk's crt does not build an aux
  // vector and nothing calls __init_elf_aux_vector, so _elf_aux_info returns ENOSYS (auxv.c:134). So
  // the sysctl answered. ORB-78, which also deleted liborbis's orbis_sysconf: it reimplemented this
  // query over the same sysctl and nothing ever called it.
  say("m.cpus      _SC_NPROCESSORS_ONLN %ld, CONF %ld   <- want 8 and 8. The C library answers this over"
      " sysctl(CTL_HW, HW_NCPU), so a wrong number here means sysctl stopped working (ORB-78)",
      sysconf(_SC_NPROCESSORS_ONLN), sysconf(_SC_NPROCESSORS_CONF));
}

/* 4. The four pthread attribute types. musl declared them smaller than Sony writes, which is what
 *    this was built to catch. ⚠ UNDER FreeBSD's HEADERS THEY ARE OPAQUE POINTERS, so the `>= 8`
 *    below is true by construction and no longer a defect probe - cmake/orbsdk/package.cmake
 *    asserts exactly that. What the check still earns is the thread that starts and returns, and
 *    the default stack against the 64 KiB floor orbis_thread.cpp raises (ORB-44). */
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

// libc++'s wide streams go through fputwc, fgetwc and ungetwc. The SDK's were 16-bit (ORB-42.2);
// the sysroot's are FreeBSD's own, on the 32-bit wchar_t decision-15 fixed - there is no
// orbis_wchar32.c in this tree and there has not been since ORB-58. A character outside the BMP,
// through a FILE in memory.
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

  // A std::wstring through the libc's converters and back, which is what a port actually does with a
  // path or a label (sonic3air keeps paths as std::wstring). wcstombs and mbstowcs are the C locale's
  // __wcsnrtombs and __mbsnrtowcs, so this fails on the first non-Latin-1 character under FreeBSD's
  // single-byte C locale and round-trips under decision-27's UTF-8 one. ORB-61.
  {
    const std::wstring w = L"aé€\U0001F600";
    char mb[32] = {};
    const size_t n = std::wcstombs(mb, w.c_str(), sizeof mb);
    wchar_t back2[8] = {};
    const size_t m = n == (size_t)-1 ? (size_t)-1 : std::mbstowcs(back2, mb, 8);
    const bool same = m == w.size() && w == back2;
    say("wide.wstr   wcstombs %ld bytes, mbstowcs %ld chars, round trip %s   <- want 10, 4, identical;"
        " -1 means the C locale refused a character outside Latin-1 (ORB-61, decision-27)",
        (long)n, (long)m, same ? "identical" : "DIFFERENT");
  }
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
  // ⚠ ONE SLOT PER THREAD, NOT ONE SHARED. The first version of this had a single go/got/ran
  // triple, and the thread started after the load raced the thread started before it for the same
  // wake-up: setting go = 2 to retire the second one retired the first as well, so round 2 reported
  // -3 (no answer) and looked exactly like a platform defect. It was this probe's bug. A shared
  // rendezvous between two threads that must be told apart is not a rendezvous.
  struct Slot {
    volatile int go = 0;                // 0 wait, 1 call it, 2 stop
    volatile int got = -1;              // what it returned
    volatile int ran = 0;
  };
  Slot pre, post;
};
TlsProbe g_probe;

// The body both probe threads run: wait on its own slot, call the module's function, report.
// ⚠ IT IS THE ENTRY FOR BOTH THE `pre` AND THE `post` THREAD, so nothing about WHEN a thread was
// started belongs here - the two callers are the ones that differ, and each says so at its
// pthread_create. It answers once per round rather than once because a module loaded, unloaded and
// loaded again is what a frontend does to a core - RetroArch loads one three times in one run, once
// to read its info and twice for real - and a DTV slot reused after an unload is a different
// question from one grown for the first time.
void *tls_probe_thread(void *arg) {
  TlsProbe::Slot &me = *static_cast<TlsProbe::Slot *>(arg);
  for (;;) {
    while (me.go == 0) usleep(1000);
    if (me.go == 2) return nullptr;
    me.got = g_probe.fn ? g_probe.fn(0xBEEF1234UL) : -2;
    me.go = 0;
    me.ran = 1;
  }
}
}  // namespace

static void check_module_tls() {
  // ⚠ THE THREAD STARTS FIRST, BEFORE ANY LOAD, AND THAT ORDER IS THE WHOLE POINT: kept alive
  // across every load below, so this thread's DTV predates every module in the run.
  pthread_t pre{};
  if (pthread_create(&pre, nullptr, tls_probe_thread, &g_probe.pre) != 0) {
    say("module.tls  pthread_create failed before the load");
    return;
  }
  auto ask = [](TlsProbe::Slot &sl) -> int {
    sl.ran = 0; sl.got = -1; sl.go = 1;
    for (int i = 0; i < 3000 && !sl.ran; ++i) usleep(1000);
    return sl.ran ? sl.got : -3;
  };

  int pre_r[2] = {-9, -9}, main_r[2] = {-9, -9}, post_r[2] = {-9, -9};
  unsigned unload_rc[2] = {0, 0};
  for (int round = 0; round < 2; ++round) {
    const int32_t h = sceKernelLoadStartModule("/app0/g1mod.prx", 0, nullptr, 0, nullptr, nullptr);
    if (h < 0) {
      g_probe.pre.go = 2; pthread_join(pre, nullptr);
      say("module.tls  round %d load -> 0x%08x   <- want a handle; a second load after an unload is "
          "what a frontend does to a core", round + 1, (unsigned)h);
      return;
    }
    void *chk = nullptr;
    if (sceKernelDlsym(h, "g1mod_tls_check", &chk) != 0 || !chk) {
      g_probe.pre.go = 2; pthread_join(pre, nullptr);
      say("module.tls  round %d dlsym g1mod_tls_check failed", round + 1);
      return;
    }
    g_probe.fn = reinterpret_cast<int (*)(unsigned long)>(chk);

    // The loading thread: its DTV is also from before the load, but it is the thread that ran the
    // module's constructors, so the loader may have grown this one and not the other.
    main_r[round] = g_probe.fn(0x11111111UL);
    pre_r[round] = ask(g_probe.pre);

    // A thread started after the load, which is the case a DTV built from scratch covers.
    pthread_t post{};
    post_r[round] = -4;
    if (pthread_create(&post, nullptr, tls_probe_thread, &g_probe.post) == 0) {
      post_r[round] = ask(g_probe.post);
      g_probe.post.go = 2;
      pthread_join(post, nullptr);
    }

    int32_t res = 0;
    unload_rc[round] = unsigned(sceKernelStopUnloadModule(h, 0, nullptr, 0, nullptr, &res));
    g_probe.fn = nullptr;
  }
  g_probe.pre.go = 2;
  pthread_join(pre, nullptr);
  say("module.tls  round 1 before/loading/after %d/%d/%d unload 0x%x; round 2 (after an unload and a "
      "reload) %d/%d/%d unload 0x%x   <- want 7 six times; 1 the module's own __thread, 2 malloc "
      "through __je_tsd_tls, 4 snprintf through the locale",
      pre_r[0], main_r[0], post_r[0], unload_rc[0],
      pre_r[1], main_r[1], post_r[1], unload_rc[1]);
}

// ORB-63: calloc HAS TO ZERO, AND FOR A WHILE IT DID NOT.
//
// orbsdk's jemalloc page hooks made pages_decommit report SUCCESS for pages served out of the
// direct-memory carve, because there is genuinely nothing to decommit there. jemalloc reads a
// successful decommit as a promise that the pages are gone and come back untouched: arena.c stamps
// the run CHUNK_MAP_DECOMMITTED, clears flag_unzeroed, skips the purge, and when the run is reused
// for a large allocation with zero = true it takes the branch commented "The run is untouched, and
// therefore zeroed" and does no memset. calloc returned its previous occupant's bytes.
//
// It took a #GP in Mesa to find, because a dirty calloc is invisible until something in the reused
// bytes is read as a pointer - RADV's 14-entry stage array came back holding 0x0500000000001494
// where a nir_shader * belonged. So this is the guard, and it has to exercise the whole cycle: a
// FRESH chunk is genuinely zero (__orbsdk_pages_map memsets it), and only a run that was dirtied,
// freed, purged and handed out again can show the defect.
static void check_calloc_zeroes() {
  // Large enough to be a large allocation rather than a small-class one, which is the path through
  // arena_run_split_large_helper; RADV's array is 14 * 6840 = 95760 bytes and this is the same shape.
  constexpr size_t kSize = 96UL * 1024UL;
  constexpr int kRounds = 8;
  size_t dirty_seen = 0, first_bad = 0;
  unsigned long long bad_word = 0;
  int bad_round = -1;

  for (int round = 0; round < kRounds && bad_round < 0; ++round) {
    // Dirty it through malloc, so nothing can claim calloc itself wrote the pattern.
    void *p = std::malloc(kSize);
    if (!p) { say("calloc.zero malloc(%zu) failed in round %d", kSize, round); return; }
    std::memset(p, 0x5A, kSize);
    std::free(p);
    // Give jemalloc a reason to purge the run rather than keep it cached, which is what puts it
    // through the decommit path at all.
    void *big = std::malloc(kSize * 4);
    if (big) { std::memset(big, 0xA5, kSize * 4); std::free(big); }

    unsigned char *q = static_cast<unsigned char *>(std::calloc(1, kSize));
    if (!q) { say("calloc.zero calloc(%zu) failed in round %d", kSize, round); return; }
    for (size_t i = 0; i < kSize; ++i) {
      if (q[i] != 0) {
        ++dirty_seen;
        if (bad_round < 0) {
          bad_round = round;
          first_bad = i;
          std::memcpy(&bad_word, q + (i & ~size_t(7)), sizeof bad_word);
        }
      }
    }
    std::free(q);
  }
  if (bad_round < 0)
    say("calloc.zero %d rounds of %zu KiB dirtied, freed and re-calloc'd: every byte zero   "
        "<- want this line; a nonzero byte is jemalloc skipping the memset because a decommit "
        "claimed success (ORB-63)", kRounds, kSize / 1024);
  else
    say("calloc.zero FAILED round %d: %zu nonzero byte(s), first at offset %zu, the qword there is "
        "0x%016llx   <- calloc is handing back its previous occupant",
        bad_round, dirty_seen, first_bad, bad_word);
}

// ORB-63: WHICH WORD OF THE ucontext IS WHICH REGISTER, measured rather than assumed.
//
// A crash report is only as useful as the register dump is readable, and RetroArch's is not: its
// handler prints the ucontext as raw u64 words because the field names could not be trusted - it said
// so itself, "found a context at ctx[8] but mc_addr 0 does not match si_addr". So a SIGBUS in
// ralloc_free arrived with the faulting pointer somewhere in a list of 64 numbers and no way to say
// which. That is one console run wasted per crash, for as long as it stays unmeasured.
//
// So: fault on purpose, with a sentinel in every argument register and a known address, and report
// the word index each sentinel turned up at. Nothing here is a pass or a fail - it is a map, and it
// goes in the log so the next crash dump can be read without a second run.
namespace {
sigjmp_buf g_mc_jmp;
volatile int g_mc_words[80];
volatile int g_mc_n;
volatile unsigned long g_mc_rip_word = ~0UL, g_mc_rdi_word = ~0UL, g_mc_rsi_word = ~0UL,
                       g_mc_rdx_word = ~0UL, g_mc_rsp_word = ~0UL, g_mc_addr_word = ~0UL;
volatile unsigned long g_mc_fault_rip;
volatile unsigned long g_mc_base = ~0UL, g_mc_addr, g_mc_si;

constexpr unsigned long kRdi = 0xD1D1D1D100000008UL;   // also the address faulted on, low half
constexpr unsigned long kRsi = 0x5151515151515151UL;
constexpr unsigned long kRdx = 0xDADADADADADADADAUL;

// ⚠ THE BASE COMES FROM THE SAME ANCHOR liborbis's HANDLER USES, NOT FROM A SEARCH FOR VALUES.
// The first version of this scanned every word for each sentinel and took the first hit, and it
// reported rip at word 15 - which is mc_rax, because `leaq 1f(%rip), %rax` had left the label
// address there before the fault. A first match is not a measurement. On FreeBSD/amd64 a user
// thread's selectors are fixed, mc_cs 0x43 and mc_ss 0x3b three words apart, so finding that pair
// fixes every other field; runtime/liborbis/src/orbis_boot.cpp calibrates itself the same way and
// this is its regression test.
void mc_handler(int, siginfo_t *si, void *uc) {
  const unsigned long *w = reinterpret_cast<const unsigned long *>(uc);
  int mc = -1;
  for (int i = 21; i + 3 < 96; ++i)
    if (w[i] == 0x43UL && w[i + 3] == 0x3bUL) { mc = i - 21; break; }
  if (mc >= 0) {
    g_mc_rdi_word = (w[mc + 1] == kRdi) ? unsigned(mc + 1) : ~0UL;
    g_mc_rsi_word = (w[mc + 2] == kRsi) ? unsigned(mc + 2) : ~0UL;
    g_mc_rdx_word = (w[mc + 3] == kRdx) ? unsigned(mc + 3) : ~0UL;
    g_mc_rip_word = (w[mc + 20] == g_mc_fault_rip) ? unsigned(mc + 20) : ~0UL;
    g_mc_rsp_word = unsigned(mc + 23);
    g_mc_base = unsigned(mc);
    g_mc_addr = w[mc + 17];
    g_mc_si = si ? reinterpret_cast<unsigned long>(si->si_addr) : 0;
  }
  siglongjmp(g_mc_jmp, 1);
}
}  // namespace

static void check_mcontext_layout() {
  struct sigaction sa{}, old_segv{}, old_bus{};
  sa.sa_sigaction = mc_handler;
  sa.sa_flags = SA_SIGINFO;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGSEGV, &sa, &old_segv) != 0 || sigaction(SIGBUS, &sa, &old_bus) != 0) {
    say("mcontext    sigaction failed; no register map");
    return;
  }
  int taken = 0;
  if (sigsetjmp(g_mc_jmp, 1) == 0) {
    // ⚠ THE FAULTING INSTRUCTION'S ADDRESS IS RECORDED BEFORE IT FAULTS, so the handler can look for
    // it. A label on the instruction, not a guess at where the compiler put it.
    asm volatile(
        "leaq 1f(%%rip), %%rax\n\t"
        "movq %%rax, %0\n\t"
        "movq %1, %%rdi\n\t"
        "movq %2, %%rsi\n\t"
        "movq %3, %%rdx\n\t"
        "1: movq (%%rdi), %%rax\n\t"
        : "=m"(g_mc_fault_rip)
        : "r"(kRdi), "r"(kRsi), "r"(kRdx)
        : "rax", "rdi", "rsi", "rdx", "memory");
  } else {
    taken = 1;
  }
  sigaction(SIGSEGV, &old_segv, nullptr);
  sigaction(SIGBUS, &old_bus, nullptr);
  if (!taken) { say("mcontext    the deliberate fault did not fault; no register map"); return; }
  auto w = [](unsigned long v) { return v == ~0UL ? -1 : int(v); };
  const char *si_is = (g_mc_si == g_mc_fault_rip) ? "rip"
                    : (g_mc_si == g_mc_addr && g_mc_addr != 0) ? "mc_addr" : "NEITHER";
  say("mcontext    mcontext at word %d; rdi %d rsi %d rdx %d rip %d rsp %d; mc_addr 0x%llx, "
      "si_addr 0x%llx = %s   <- want the five indices to be base+1,2,3,20,23 and si_addr = rip, "
      "which is what liborbis's handler now relies on",
      w(g_mc_base), w(g_mc_rdi_word), w(g_mc_rsi_word), w(g_mc_rdx_word), w(g_mc_rip_word),
      w(g_mc_rsp_word), (unsigned long long)g_mc_addr, (unsigned long long)g_mc_si, si_is);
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
  /* The variant is compiled in so a klog pasted out of context still says which build produced it.
   * ⚠ It was not enough: a variant is a human label and two builds share one. ORB-91's stamp follows
   * immediately and carries the commit, the package name and the firmware. */
  say("orbsdk G1 smoke, libc++ %d, variant: %s", _LIBCPP_VERSION, G1_VARIANT);
  stamp_provenance();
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
  check_calloc_zeroes();
  check_mcontext_layout();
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
  // ⚠ AFTER the kernel structures and BEFORE check_signal_fix, deliberately: its last probe hands a
  // Sce function a buffer that runs into a PROT_NONE page, and on this console a fault ends the
  // process (doc-4). Everything above it has already printed by then, and check_signal_fix installs
  // handlers of its own that this must not be running inside. ORB-88.
  measure_sce_structs();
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

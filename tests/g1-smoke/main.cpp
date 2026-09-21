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
#include <filesystem>
#include <mutex>
#include <pthread.h>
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

} // namespace

int main() {
#ifndef G1_VARIANT
#  define G1_VARIANT "overlay complete"
#endif
  /* The variant is compiled in so a klog pasted out of context still says which build produced it. */
  say("orbsdk G1 smoke, libc++ %d, variant: %s", _LIBCPP_VERSION, G1_VARIANT);
  say("concepts    compiled; twice(21) = %d   <- want 42", twice(21));

  std::vector<std::string> v{"gamma", "alpha", "beta"};
  std::sort(v.begin(), v.end());
  say("algorithm   %s %s %s   <- want alpha beta gamma", v[0].c_str(), v[1].c_str(), v[2].c_str());

  check_condition_variable();
  check_filesystem();
#if !defined(G1_NO_NLINK_CODE) && !defined(G1_SKIP_NLINK_CALL)
  check_nlink();
#endif
  check_stat_family();
  check_threads();

  say("done");
  return 0;
}

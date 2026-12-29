// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The C and C++ runtime on a PlayStation 5, one line per fact, and what is still open about its memory calls
// (doc-33). Every line goes to the debug channel, because stdout does not reach klog there (doc-29). A step
// says its name first, so that the last line of a crash names it. It ends by returning from main.
#include <prospero/libkernel.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>

#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

static int failures;
__attribute__((format(printf, 1, 2))) static void say(const char* format, ...) {
  char line[400];
  int n = std::snprintf(line, sizeof line, "[rt] ");
  va_list ap;
  va_start(ap, format);
  std::vsnprintf(line + n, sizeof line - n - 1, format, ap);
  va_end(ap);
  std::strcat(line, "\n");
  sceKernelDebugOutText(0, line);
}
static void check(bool ok, const char* what) {
  if (!ok) failures++;
  say("%s %s", ok ? "ok  " : "FAIL", what);
}

static int dropped;
struct Drop { int id = 0; ~Drop() { if (id) dropped++; } };
static thread_local Drop drop;
static std::map<std::string, int> built_before_main = {{"a", 1}, {"b", 2}};

static void hexdump(const char* what, const unsigned char* p, size_t n) {
  for (size_t o = 0; o < n; o += 32) {
    char text[65] = "";
    for (size_t i = 0; i < 32 && o + i < n; i++) std::snprintf(text + 2 * i, 3, "%02x", p[o + i]);
    say("%s+0x%02zx %s", what, o, text);
  }
}
static void query(const char* what, const void* p, int second, size_t size) {
  unsigned char info[0x120];
  std::memset(info, 0xaa, sizeof info);
  const int rc = sceKernelVirtualQuery(p, second, info, size);
  say("query %s %p arg2 %d size 0x%zx rc 0x%x", what, p, second, size, unsigned(rc));
  if (rc == 0) hexdump("  info", info, 0x50);
}
// A directory as the kernel, the C library and libc++ give it.
static void list(const char* path) {
  alignas(16) static unsigned char raw[0x20000];
  errno = 0;
  int fd = open(path, O_RDONLY | O_DIRECTORY);
  say("open of the directory %d errno %d", fd, errno);
  if (fd >= 0) {
    struct stat st = {};
    const int rc = fstat(fd, &st);
    say("fstat %d mode 0%o blksize %d", rc, unsigned(st.st_mode), int(st.st_blksize));
    close(fd);
    for (const int size : {0x200, 0x4000, 0x8000, 0x10000, 0x14000, 0x20000}) {
      long base = 0;
      fd = open(path, O_RDONLY | O_DIRECTORY);
      errno = 0;
      const int n = getdirentries(fd, reinterpret_cast<char*>(raw), size, &base);
      say("getdirentries of 0x%x bytes %d errno %d", size, n, errno);
      if (n > 0 && size == 0x10000) hexdump("  raw", raw, n < 0x80 ? size_t(n) : 0x80);
      close(fd);
    }
  }
  errno = 0;
  DIR* d = opendir(path);
  say("opendir %s errno %d", d ? "works" : "fails", errno);
  if (d) {
    errno = 0;
    while (const dirent* e = readdir(d)) say("readdir '%s' type %d reclen %d", e->d_name, e->d_type, e->d_reclen);
    say("readdir ends, errno %d", errno);
    closedir(d);
  }
  std::error_code ec;
  int n = 0;
  for (std::filesystem::directory_iterator i(path, ec), end; !ec && i != end; i.increment(ec)) n++;
  say("directory_iterator %d entries, %d %s", n, ec.value(), ec.message().c_str());
}
// Microseconds for one pass over the block: writing it, then reading it. Cached memory reads far faster.
static void speed(int type, volatile uint64_t* p, size_t bytes) {
  using clock = std::chrono::steady_clock;
  const size_t n = bytes / 8;
  const auto a = clock::now();
  for (size_t i = 0; i < n; i++) p[i] = i;
  const auto b = clock::now();
  uint64_t sum = 0;
  for (size_t i = 0; i < n; i++) sum += p[i];
  const auto c = clock::now();
  say("type 0x%x write %lld us, read %lld us, sum %s", type,
      (long long)std::chrono::duration_cast<std::chrono::microseconds>(b - a).count(),
      (long long)std::chrono::duration_cast<std::chrono::microseconds>(c - b).count(),
      sum == uint64_t(n) * (n - 1) / 2 ? "right" : "WRONG");
}

int main() {
  say("orbsdk runtime test, " __DATE__ " " __TIME__);
  check(built_before_main.size() == 2, "a static map was built before main");

  say("step stdout");
  struct stat st = {};
  for (int fd = 0; fd < 3; fd++) {
    errno = 0;
    const int rc = fstat(fd, &st);
    say("fd %d fstat %d errno %d mode 0%o rdev 0x%x", fd, rc, errno, unsigned(st.st_mode), unsigned(st.st_rdev));
  }
  errno = 0;
  const ssize_t wrote = write(1, "[rt-write] descriptor 1\n", 24);
  say("write(1) %zd errno %d", wrote, errno);
  std::printf("[rt-printf] stdout %.2f\n", 1.25);
  say("isatty(1) %d; the printf above comes %s", isatty(1), "before this line only if stdout is line buffered");
  std::fflush(stdout);
  std::fprintf(stderr, "[rt-stderr] %s\n", "stderr");
  {
    const int file = open("/data/orbsdk-runtime-stdout", O_RDWR | O_CREAT | O_TRUNC, 0666), old = dup(1);
    const int moved = dup2(file, 1);
    say("dup2 of a file onto 1: %d errno %d", moved, moved < 0 ? errno : 0);
    if (moved == 1) {
      write(1, "to the file", 11);
      struct stat f = {};
      fstat(file, &f);
      check(f.st_size == 11, "a redirected descriptor 1 writes to its file");
      dup2(old, 1);
    }
    close(old); close(file); unlink("/data/orbsdk-runtime-stdout");
  }

  say("step errno");
  errno = 0;
  check(open("/app0/no-such-file", O_RDONLY) == -1 && errno == ENOENT, "open of a missing file is ENOENT");
  check(sysconf(_SC_PAGESIZE) == 16384, "the page size is 16384");

  say("step malloc");
  {
    std::vector<char*> v;
    for (size_t i = 0; i < 2000; i++) { v.push_back(static_cast<char*>(std::malloc(i * 37 + 1))); std::memset(v[i], int(i), i * 37 + 1); }
    bool same = true;
    for (size_t i = 0; i < v.size(); i++) { same &= v[i][i * 37] == char(i); std::free(v[i]); }
    check(same, "2000 small blocks keep their bytes");
    char* big = static_cast<char*>(std::malloc(64u << 20));
    check(big != nullptr, "malloc of 64 MiB");
    if (big) { for (size_t i = 0; i < 64u << 20; i += 4096) big[i] = 1; std::free(big); }
  }

  say("step exceptions");
  try { throw std::runtime_error("thrown"); }
  catch (const std::exception& e) { check(!std::strcmp(e.what(), "thrown"), "an exception is caught by its base"); }

  say("step threads");
  {
    std::mutex m; std::condition_variable cv; bool ready = false; int seen = 0;
    std::thread t([&] {
      drop.id = 1;
      std::unique_lock<std::mutex> l(m);
      cv.wait(l, [&] { return ready; });
      try { throw 7; } catch (int i) { seen = i; }
    });
    { std::lock_guard<std::mutex> l(m); ready = true; }
    cv.notify_one();
    t.join();
    check(seen == 7, "a second thread waited, threw and caught");
    check(dropped == 1, "its thread_local was destroyed once");
  }

  say("step clock");
  {
    const auto a = std::chrono::steady_clock::now();
    std::this_thread::sleep_for(std::chrono::milliseconds(200));
    const long long ms = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - a).count();
    say("slept 200 ms, the clock says %lld", ms);
    check(ms >= 199 && ms < 400, "steady_clock runs at the right speed");
    check(time(nullptr) > 1767000000, "the date is after 2025");
  }

  say("step streams");
  { std::ostringstream s; s << 3.5 << ' ' << std::hex << 255; check(s.str() == "3.5 ff", "ostringstream"); }

  say("step random");
  { const uint32_t a = arc4random(), b = arc4random(), c = arc4random(); check(!(a == b && b == c), "arc4random gives different numbers"); }

  say("step files");
  {
    namespace fs = std::filesystem;
    std::error_code ec;
    const fs::path dir = "/data/orbsdk-runtime-test";
    fs::create_directories(dir, ec);
    say("create_directories: %d %s", ec.value(), ec.message().c_str());
    if (!ec) {
      { std::ofstream f(dir / "a.txt"); f << "hello"; }
      fs::rename(dir / "a.txt", dir / "b.txt", ec);
      std::string text;
      { std::ifstream f(dir / "b.txt"); f >> text; }
      check(!ec && text == "hello" && fs::file_size(dir / "b.txt", ec) == 5, "a file is written, renamed, read and measured");
      list(dir.c_str());
      // The directory is this program's own, by its name.
      const auto removed = fs::remove_all(dir, ec);
      say("remove_all: %lld, %d %s", (long long)removed, ec.value(), ec.message().c_str());
      check(!ec && removed == 2 && !fs::exists(dir), "and removed with its directory");
      if (fs::exists(dir)) {
        errno = 0;
        int rc = unlink((dir / "b.txt").c_str());
        say("unlink %d errno %d", rc, errno);
        errno = 0;
        rc = rmdir(dir.c_str());
        say("rmdir %d errno %d", rc, errno);
      }
    }
  }

  say("step appinfo");
  {
    unsigned char info[0x100];
    std::memset(info, 0xaa, sizeof info);
    const int rc = sceKernelGetAppInfo(getpid(), info);
    say("sceKernelGetAppInfo rc 0x%x", unsigned(rc));
    // Bytes 0x10 to 0x1a are the title id on the PlayStation 4; the rest is not printed whole.
    say("title id at 0x10: '%.10s'", rc == 0 ? reinterpret_cast<char*>(info + 0x10) : "");
    unsigned end = sizeof info;
    while (end && info[end - 1] == 0xaa) end--;
    say("bytes written 0x%x", end);
  }

  say("step memory types");
  for (const int type : {0x0, 0x3, 0xa, 0xb, 0xc}) {
    const size_t size = 4u << 20;
    int64_t at = -1;
    void* p = nullptr;
    int rc = sceKernelAllocateDirectMemory(0, int64_t(sceKernelGetDirectMemorySize()), size, 0x10000, type, &at);
    say("type 0x%x allocate rc 0x%x at 0x%llx", type, unsigned(rc), (long long)at);
    if (rc != 0) continue;
    rc = sceKernelMapNamedDirectMemory(&p, size, PROT_READ | PROT_WRITE, 0, at, 0x10000, "orbsdk-direct");
    say("type 0x%x map rc 0x%x at %p", type, unsigned(rc), p);
    if (rc == 0) {
      query("direct", static_cast<char*>(p) + 0x4000, 0, 0x48);
      speed(type, static_cast<volatile uint64_t*>(p), size);
      sceKernelMunmap(p, size);
    }
    sceKernelReleaseDirectMemory(at, size);
  }

  say("step queries");
  {
    int local = 0;
    query("stack", &local, 0, 0x48);
    query("code", reinterpret_cast<const void*>(&main), 0, 0x48);
    for (const size_t size : {0x40, 0x47, 0x50, 0x100}) query("stack", &local, 0, size);
    for (const int second : {0, 1}) query("unmapped", reinterpret_cast<const void*>(0x10000), second, 0x48);
    void* r = nullptr;
    const int rc = sceKernelReserveVirtualRange(&r, 0x100000, 0, 0x4000);
    say("reserve rc 0x%x at %p", unsigned(rc), r);
    if (rc == 0) { query("reserved", static_cast<char*>(r) + 0x4000, 0, 0x48); sceKernelMunmap(r, 0x100000); }
  }

  say("done, %d failure(s); returning from main", failures);
  return 0;
}

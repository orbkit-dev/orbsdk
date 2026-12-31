// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Files: relative paths (doc-6), std::filesystem without the *at calls that the kernel refuses (doc-20),
// and the C library's functions that stand on stat.
#include "check.h"

#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <glob.h>
#include <orbis_paths.h>
#include <string>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

namespace {
namespace fs = std::filesystem;
const fs::path dir = "/data/orbsdk-test";

void filesystem() {
  std::error_code ec;
  { std::ofstream(dir / "a.txt") << "hello"; }
  fs::rename(dir / "a.txt", dir / "b.txt", ec);
  std::string text;
  { std::ifstream(dir / "b.txt") >> text; }
  check(!ec && text == "hello" && fs::file_size(dir / "b.txt", ec) == 5, "a file is written, renamed, read and measured");
  int entries = 0;
  for (fs::directory_iterator i(dir, ec), end; !ec && i != end; i.increment(ec)) entries += i->path().filename() == "b.txt" && i->is_regular_file();
  check(!ec && entries == 1, "a directory is read");
  const auto then = fs::file_time_type{} + std::chrono::seconds(1000000000);
  fs::last_write_time(dir / "b.txt", then, ec);
  check(!ec && fs::last_write_time(dir / "b.txt", ec) == then, "the time of a file is set");
  fs::permissions(dir / "b.txt", fs::perms::owner_read, ec);
  check(!ec && (fs::status(dir / "b.txt", ec).permissions() & fs::perms::all) == fs::perms::owner_read, "and its permissions");
}

void stands_on_stat() {
  const std::string path = dir / "map.bin";
  { std::ofstream f(path); for (int i = 0; i < 5000; ++i) f.put(char('a' + i % 26)); }
  struct stat st = {};
  const int fd = open(path.c_str(), O_RDONLY);
  void* p = fstat(fd, &st) == 0 && st.st_size == 5000 ? mmap(nullptr, 5000, PROT_READ, MAP_SHARED, fd, 0) : MAP_FAILED;
  close(fd);
  check(p != MAP_FAILED && static_cast<char*>(p)[4999] == 'a' + 4999 % 26, "a file is mapped");
  if (p != MAP_FAILED) munmap(p, 5000);
  char real[PATH_MAX] = {};
  const char* found = realpath(path.c_str(), real);
  check(found && path == found, "realpath of an absolute path");
  glob_t g = {};
  const bool matched = glob((dir / "ma*.bin").c_str(), 0, nullptr, &g) == 0 && g.gl_pathc == 1;
  globfree(&g);
  check(matched, "glob");
}

void relative() {
#ifdef __PROSPERO__
  orbis_set_anchor_root("/app0/");
#endif
  remove("sdk-test/moved");
  rmdir("sdk-test");
  struct stat st = {};
  int fd = -1;
  bool good = mkdir("sdk-test", 0777) == 0 && (fd = open("sdk-test/file", O_CREAT | O_RDWR, 0666)) >= 0;
  if (fd >= 0) good &= write(fd, "0123456789", 10) == 10 && close(fd) == 0;
  good &= access("sdk-test/file", R_OK | W_OK) == 0 && truncate("sdk-test/file", 4) == 0;
  good &= stat("sdk-test/file", &st) == 0 && st.st_size == 4 && lstat("sdk-test/file", &st) == 0;
  const timeval when[2] = {{1000000000, 0}, {1000000000, 0}};
  good &= utimes("sdk-test/file", when) == 0 && stat("sdk-test/file", &st) == 0 && st.st_mtim.tv_sec == 1000000000;
  good &= chmod("sdk-test/file", 0600) == 0;
  good &= rename("sdk-test/file", "sdk-test/moved") == 0 && access("sdk-test/file", F_OK) == -1 && errno == ENOENT;
  good &= remove("sdk-test/moved") == 0 && rmdir("sdk-test") == 0 && stat("sdk-test", &st) == -1;
  check(good, "every function takes a relative path");
  char before[PATH_MAX] = {}, now[PATH_MAX] = {}, small[2];
  good = getcwd(before, sizeof before) != nullptr && before[0] == '/' && getcwd(small, 2) == nullptr && errno == ERANGE;
  good &= chdir((dir.string() + "/./sub/../sub//").c_str()) == 0 && getcwd(now, sizeof now) != nullptr && dir / "sub" == now;
  good &= chdir("..") == 0 && fs::current_path() == dir && access("map.bin", R_OK) == 0 && fs::absolute("sub") == dir / "sub";
  good &= chdir("map.bin") == -1 && errno == ENOTDIR && chdir("no-such") == -1 && errno == ENOENT && fs::current_path() == dir;
  good &= chdir("/app0/") == 0 && access("eboot.bin", F_OK) == 0 && chdir(before) == 0;
  check(good, "chdir changes where a relative path goes, and getcwd tells it");
  check(open(std::string(2000, 'x').c_str(), O_RDONLY) == -1 && errno == ENAMETOOLONG, "a path that is too long is refused as one");
}
}  // namespace

void test_files() {
  std::error_code ec;
  fs::remove_all(dir, ec);
  check(fs::create_directories(dir / "sub", ec) && !ec, "directories are made");
  filesystem();
  stands_on_stat();
  relative();
  check(fs::remove_all(dir, ec) == 4 && !ec && !fs::exists(dir), "and removed with what is in them");
}

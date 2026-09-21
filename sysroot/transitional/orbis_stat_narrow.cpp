// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: BSD-2-Clause
//
// stat, lstat and fstatat for the narrow ABI: the predecessor overlay's stat interposer with the
// layout translation taken out and everything else kept. See doc-6.
//
// ⚠ TRANSITIONAL. The C library does all of this natively once it is ours (decision-4): cwd tracking,
// a real lstat, a real fstatat. This file is deleted then, not ported.
#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <fcntl.h>
#include <sys/stat.h>

static_assert(sizeof(mode_t) == 2, "orbis_stat_narrow is only correct for the narrow ABI");

// From the predecessor overlay's orbis_paths.o, which a narrow build still links.
namespace orbis { const char* anchorPath(const char* path, char* buf, size_t bufSize); }

// libkernel's stat. Writes the kernel's own layout, which in the narrow ABI is the header's layout.
extern "C" int32_t sceKernelStat(const char* path, struct stat* out);

// The kernel refuses relative paths, and open() is anchored by orbis_paths.o. stat must be anchored
// the same way or a file written through a relative open cannot be stat'ed through the same name —
// which is how a save game written by the title stops appearing in its own load menu.
extern "C" int stat(const char* path, struct stat* out) {
  if (path == nullptr || out == nullptr) { errno = EFAULT; return -1; }
  char abuf[512] = {};
  const char* apath = orbis::anchorPath(path, abuf, sizeof(abuf));
  const int32_t rc = sceKernelStat(apath, out);
  if (rc != 0) {
    errno = (static_cast<uint32_t>(rc) >> 16) == 0x8002 ? (rc & 0xFFFF) : EIO;
    return -1;
  }
  return 0;
}

// The SDK's libc.a defines lstat as fstatat(AT_FDCWD, ..., AT_SYMLINK_NOFOLLOW) and fstatat as a stub
// that sets ENOSYS and returns -1, unconditionally. No symlinks exist on the filesystems a title
// reads, so lstat and stat answer the same question.
extern "C" int lstat(const char* path, struct stat* out) { return stat(path, out); }

// The two forms that occur in practice: an absolute path, and a path relative to AT_FDCWD. Anything
// else keeps the ENOSYS the SDK returned rather than answering about the wrong file.
extern "C" int fstatat(int fd, const char* path, struct stat* out, int flag) {
  (void)flag;
  if (path == nullptr || out == nullptr) { errno = EFAULT; return -1; }
  if (path[0] == '/' || fd == AT_FDCWD) return stat(path, out);
  errno = ENOSYS;
  return -1;
}

// The *64 spellings. musl defines lstat64 and fstatat64 as weak aliases in the same archive members as
// its lstat and fstatat, so anything that names the *64 form would pull those members in — and with
// them a second, strong definition of lstat, which is a duplicate-symbol link error. Defining the
// aliases here means those members are never needed.
extern "C" int lstat64(const char*, struct stat*) __attribute__((alias("lstat")));
extern "C" int fstatat64(int, const char*, struct stat*, int) __attribute__((alias("fstatat")));

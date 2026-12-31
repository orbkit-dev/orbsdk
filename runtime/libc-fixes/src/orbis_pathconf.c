// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// pathconf(), which libkernel has for a descriptor only. std::filesystem's current_path() asks it for the longest path,
// so that answer needs no file. A file of its own, because some programs bring this function themselves. doc-6.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <unistd.h>

long
pathconf(const char* path, int name)
{
  if(name == _PC_PATH_MAX)
    return PATH_MAX;
  if(name == _PC_NAME_MAX)
    return NAME_MAX;
  const int fd = open(path, O_RDONLY);
  if(fd < 0)
    return -1;
  const long value = fpathconf(fd, name);
  const int  e     = errno;
  close(fd);
  errno = e;
  return value;
}

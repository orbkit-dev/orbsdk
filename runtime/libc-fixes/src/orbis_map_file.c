// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// musl's internal __map_file, compiled against the kernel's struct stat. The SDK's libc.a member reads
// st_size at the wide layout's 0x50, where the kernel keeps st_blocks, and maps that many bytes of a
// timezone, catalog or locale file (ORB-45, doc-6). Transitional: dies with the C library (ORB-18).
#include <fcntl.h>
#include <stddef.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

_Static_assert(offsetof(struct stat, st_size) == 0x48, "struct stat is not the kernel's layout");

const unsigned char *__map_file(const char *pathname, size_t *size);
const unsigned char *__map_file(const char *pathname, size_t *size)
{
   struct stat st;
   const unsigned char *map = MAP_FAILED;
   const int fd = open(pathname, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
   if (fd < 0)
      return 0;
   if (!fstat(fd, &st))
   {
      map = mmap(0, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0);
      *size = (size_t)st.st_size;
   }
   close(fd);
   return map == MAP_FAILED ? 0 : map;
}

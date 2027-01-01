// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// mprotect for a program that writes code and runs it. Memory that was made executable once stays readable, writable and
// executable: a recompiler changes the protection of 4 KiB at a time, and the console's pages have 16. doc-40.
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/mman.h>

#define PAGE  0x4000ul
#define COUNT 64

int32_t sceKernelMprotect(const void *address, size_t length, int protection);

static struct { uintptr_t from, to; } code[COUNT];
static unsigned used;
static volatile int lock;

static int
protect(uintptr_t from, uintptr_t to, int protection)
{
  const int32_t rc = sceKernelMprotect((const void*)from, to - from, protection);
  if(rc == 0)
    return 0;
  errno = rc & 0xff;
  return -1;
}

static int
is_code(uintptr_t from, uintptr_t to)
{
  int found = 0;
  while(__atomic_exchange_n(&lock, 1, __ATOMIC_ACQUIRE)) {}
  for(unsigned i = 0; i < used && !found; ++i)
    found = code[i].from <= from && to <= code[i].to;
  __atomic_store_n(&lock, 0, __ATOMIC_RELEASE);
  return found;
}

static void
remember(uintptr_t from, uintptr_t to)
{
  while(__atomic_exchange_n(&lock, 1, __ATOMIC_ACQUIRE)) {}
  // Ranges that touch become one. A full table forgets, and such memory loses its protection as it would elsewhere.
  for(unsigned i = 0; i < used;)
    if(code[i].from <= to && from <= code[i].to) {
      from = code[i].from < from ? code[i].from : from;
      to = code[i].to > to ? code[i].to : to;
      code[i] = code[--used];
      i = 0;
      }
    else
      ++i;
  if(used < COUNT) {
    code[used].from = from;
    code[used++].to = to;
    }
  __atomic_store_n(&lock, 0, __ATOMIC_RELEASE);
}

int
mprotect(const void *address, size_t length, int protection)
{
  const uintptr_t start = (uintptr_t)address, end = start + length;
  const uintptr_t from = start & ~(PAGE-1), to = (end + PAGE-1) & ~(PAGE-1);
  if(protection != PROT_NONE && length != 0 && is_code(from, to))
    return 0;
  if(protection == PROT_NONE) {
    // A guard of 4 KiB beside code: the console would take the code's page with it. Only whole pages lose their rights.
    const uintptr_t first = (start + PAGE-1) & ~(PAGE-1), last = end & ~(PAGE-1);
    return first < last ? protect(first, last, PROT_NONE) : 0;
    }
  if((protection & PROT_EXEC) == 0)
    return protect(start, end, protection);
  if(protect(from, to, PROT_READ|PROT_WRITE|PROT_EXEC) != 0)
    return -1;
  remember(from, to);
  return 0;
}

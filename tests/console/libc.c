// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The C library alone: no libc++ and no liborbis is used here.
#include "check.h"

#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

/* jemalloc writes to descriptor 2, which goes nowhere on the PlayStation 4. */
extern void (*malloc_message)(void *, const char *);
static void
to_log(void *opaque, const char *s)
{
	(void)opaque;
	say("jemalloc: %s", s);
}

/* Where the loader put the program's thread-local block, against where the linker's code looks for it. It runs before
 * anything allocates, because malloc's state is thread-local. build.sh checks that tls_probe starts the block. */
__thread volatile char tls_probe[16] = {1};
#ifdef __ORBIS__
__attribute__((constructor(101))) static void
tls_layout(void)
{
	char *tp, **dtv;
	__asm__ volatile("movq %%fs:0, %0" : "=r"(tp));
	dtv = ((char ***)tp)[1];
	if (dtv == NULL || dtv[2] != (char *)tls_probe) {
		say("FAIL the thread-local block is not where the linker's code looks; nothing else can run");
		_exit(3);
	}
}
#endif

static int constructed;
__attribute__((constructor(102))) static void
before_main(void)
{
	malloc_message = to_log;
	constructed++;
}

#define THREADS 8
#define ROUNDS 20000
#define SLOTS 64

static void *
churn(void *arg)
{
	unsigned seed = (unsigned)(uintptr_t)arg * 2654435761u;
	unsigned char *slot[SLOTS] = {0};
	size_t len[SLOTS] = {0};
	for (int i = 0; i < ROUNDS; i++) {
		seed = seed * 1103515245u + 12345u;
		int k = (seed >> 8) % SLOTS;
		if (slot[k]) {
			for (size_t j = 0; j < len[k]; j += 61)
				if (slot[k][j] != (unsigned char)(k ^ (uintptr_t)arg))
					return (void *)1;
			free(slot[k]);
			slot[k] = NULL;
		} else {
			/* Mostly small, sometimes a page or a huge allocation (jemalloc's chunk is 2 MiB). */
			size_t n = (seed >> 16) % 16 == 0 ? (seed % (3u << 20)) + 1 : (seed % 4096) + 1;
			slot[k] = malloc(n);
			if (!slot[k])
				return (void *)2;
			memset(slot[k], k ^ (uintptr_t)arg, n);
			len[k] = n;
		}
	}
	for (int k = 0; k < SLOTS; k++)
		free(slot[k]);
	return NULL;
}

static void
test_malloc_threads(void)
{
	pthread_t t[THREADS];
	int bad = 0, made = 0;
	for (int i = 0; i < THREADS; i++)
		if (pthread_create(&t[i], NULL, churn, (void *)(uintptr_t)(i + 1)) == 0)
			made++;
	for (int i = 0; i < made; i++) {
		void *r;
		pthread_join(t[i], &r);
		if (r)
			bad++;
	}
	check(made == THREADS && bad == 0, "eight threads allocate, and every block keeps its bytes");
}

/* A thread-local block larger than two pages of 4 KiB, as Mesa's is (doc-19). _ThreadRuneLocale is the C library's own, near its
 * end, and nothing has set it. */
__thread volatile unsigned char tls_bulk[9216];
__thread volatile unsigned long tls_far;
extern __thread const void *_ThreadRuneLocale;

static void *
tls_read(void *good)
{
	int zero = tls_far == 0 && _ThreadRuneLocale == NULL;
	for (size_t i = 0; i < sizeof tls_bulk; i++)
		zero &= tls_bulk[i] == 0;
	tls_far = 0x5AFEF00DUL;
	*(int *)good = zero && tls_probe[0] == 1 && tls_far == 0x5AFEF00DUL && strcasecmp("AbC", "abc") == 0;
	return NULL;
}

static void
test_tls(void)
{
	pthread_t t;
	int here = 0, there = 0;
	tls_read(&here);
	if (pthread_create(&t, NULL, tls_read, &there) == 0)
		pthread_join(t, NULL);
	check(here && there, "a thread-local block of 9 KiB starts as it should in both threads");
}

/* Memory that was used, freed and given back must read as zero from calloc (doc-26). */
static void
test_calloc(void)
{
	const size_t size = 96 * 1024;
	size_t dirty = 0;
	for (int round = 0; round < 8; round++) {
		for (size_t n = size; n <= 4 * size; n *= 4) {
			void *p = malloc(n);
			if (p)
				memset(p, 0x5A, n);
			free(p);
		}
		unsigned char *q = calloc(1, size);
		for (size_t i = 0; i < size; i++)
			dirty += q == NULL || q[i] != 0;
		free(q);
	}
	check(dirty == 0, "calloc gives zeroes");
}

static int
cmp_int(const void *a, const void *b)
{
	return *(const int *)a - *(const int *)b;
}

void
test_libc(void)
{
	char buf[256];
	check(constructed == 1, "a constructor ran once, before main");

	snprintf(buf, sizeof buf, "%d %5.2f %e %a %s %lld", 42, 3.14159, 1e-300, 1.0, "str", -(1LL << 62));
	check(strcmp(buf, "42  3.14 1.000000e-300 0x1p+0 str -4611686018427387904") == 0, "printf");
	check(strtod("2.718281828459045", NULL) == 2.718281828459045 && strtold("1.5e4000", NULL) > 1e3999L, "strtod and strtold");
	check(fabs(sin(1.0) - 0.8414709848078965) < 1e-15 && sqrt(2.0) == 1.4142135623730951 &&
	      fabs(exp(1.0) - 2.718281828459045) < 1e-15 && fabs(lgamma(10.5) - 13.940625219403763) < 1e-12, "libm");

	int a[] = {5, 3, 9, 1, 7}, key = 7;
	qsort(a, 5, sizeof a[0], cmp_int);
	check(a[0] == 1 && a[4] == 9 && bsearch(&key, a, 5, sizeof a[0], cmp_int) == &a[3], "qsort and bsearch");

	void *p = NULL;
	check(posix_memalign(&p, 1 << 16, 1000) == 0 && ((uintptr_t)p & 0xffff) == 0, "posix_memalign of 64 KiB");
	p = realloc(p, 64 << 20);
	check(p != NULL, "realloc to 64 MiB");
	if (p)
		memset(p, 1, 64 << 20);
	free(p);
	test_malloc_threads();
	test_calloc();
	test_tls();

	errno = 0;
	check(open("/app0/no-such-file", O_RDONLY) == -1 && errno == ENOENT, "open of a missing file is ENOENT");
	check(time(NULL) > 1767000000, "the date is after 2025");

	int got = 0;
	FILE *m = fmemopen(buf, sizeof buf, "w+");
	if (m) {
		fprintf(m, "stream %d", 7);
		rewind(m);
		(void)!fscanf(m, "stream %d", &got);
		fclose(m);
	}
	check(got == 7, "fmemopen, fprintf and fscanf");
	check(setlocale(LC_ALL, "C") != NULL, "setlocale");
	check(sysconf(_SC_PAGESIZE) == 16384 && getpagesize() == 16384, "the page size is 16384");
	check(sysconf(_SC_NPROCESSORS_ONLN) >= 7, "the number of processors");

	p = mmap(NULL, 1 << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	check(p != MAP_FAILED && munmap(p, 1 << 20) == 0, "mmap and munmap");
	/* Code in a part of a page. The second function is written while the first one's part is executable. */
	unsigned char *code = mmap(NULL, 1 << 16, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	int ran = 0, guard = 0;
	if (code != MAP_FAILED) {
		for (int i = 0; i < 2; i++) {
			unsigned char *at = code + 4096 * i;
			const unsigned char text[] = {0xb8, (unsigned char)(40 + i), 0, 0, 0, 0xc3};   /* mov eax, 40 + i; ret */
			int (*f)(void);
			if (mprotect(at, 4096, PROT_READ | PROT_WRITE) != 0)
				break;
			memcpy(at, text, sizeof text);
			if (mprotect(at, 4096, PROT_EXEC) != 0)
				break;
			memcpy(&f, &at, sizeof f);
			ran += f();
		}
		if (mprotect(code, 4096, PROT_NONE) == 0) {   /* a page that the console took would end the program here */
			code[4096] = 0xc3;
			guard = 1;
		}
		munmap(code, 1 << 16);
	}
	check(ran == 81, "mprotect makes code run, and a second write beside it");
	check(guard, "a guard of 4 KiB leaves the code beside it writable");
	uint32_t hits[6] = {0};
	int even = arc4random() != arc4random() || arc4random() != arc4random();
	for (int i = 0; i < 6000; i++)
		hits[arc4random_uniform(6)]++;
	for (int i = 0; i < 6; i++)
		even &= hits[i] > 800 && hits[i] < 1200;
	check(even, "arc4random gives different numbers, evenly");
}

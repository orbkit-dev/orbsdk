/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The first program on orbsdk's FreeBSD libc (ORB-57): C only, no libc++, no liborbis. Each check
 * prints one line to stdout, which is klog, and the last line counts them. What each one proves is
 * in doc-21 and ORB-57's notes.
 */
#include <sys/types.h>
#include <sys/mman.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

static int passed, failed;

static void
check(int ok, const char *what, const char *detail)
{
	if (ok)
		passed++;
	else
		failed++;
	printf("orbsdk-libc: %s %s%s%s\n", ok ? "ok  " : "FAIL", what, detail[0] ? ": " : "", detail);
}

/* jemalloc reports to fd 2, which goes nowhere on this console; route it to klog. */
extern void (*malloc_message)(void *, const char *);
static void
to_klog(void *opaque, const char *s)
{
	(void)opaque;
	write(1, "orbsdk-libc: jemalloc: ", 23);
	write(1, s, strlen(s));
}

__attribute__((constructor(102))) static void
allocator_messages(void)
{
	malloc_message = to_klog;
}

/* --- malloc from many threads -------------------------------------------------------------------- */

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
	char d[96];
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
	snprintf(d, sizeof d, "%d threads x %d rounds, %d failed", made, ROUNDS, bad);
	check(made == THREADS && bad == 0, "malloc across threads", d);
}

/* --- the rest ------------------------------------------------------------------------------------ */

static int atexit_ran;
static void on_exit_handler(void) { printf("orbsdk-libc: ok   atexit handler ran at exit\n"); }

static int ctor_ran;
__attribute__((constructor)) static void ctor(void) { ctor_ran = 1; }

static void
say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#include <stdarg.h>
static void
say(const char *fmt, ...)
{
	char b[200];
	va_list ap;
	va_start(ap, fmt);
	int n = vsnprintf(b, sizeof b, fmt, ap);
	va_end(ap);
	write(1, b, n);
}

/* The executable's static TLS block: where the loader put it (the DTV's first module entry, as in
 * FreeBSD's rtld) against where lld's local-exec code looks for it. Runs before anything allocates:
 * jemalloc's state is TLS, and a mismatch makes it read garbage. 16 bytes here make PT_TLS 0x98, a
 * size at which "round to 32" and "round to 16, plus 16" give different offsets. */
__thread volatile char tls_probe[16] = {1};
__attribute__((constructor(101))) static void
tls_layout(void)
{
	char *tp, **dtv;
	__asm__ volatile("movq %%fs:0, %0" : "=r"(tp));
	dtv = ((char ***)tp)[1];
	char *lld = (char *)tls_probe;     /* image offset 0 (build.sh checks the symbol table) */
	char *real = dtv ? dtv[2] : 0;
	say("orbsdk-libc: %s tls: the loader's block %p is where lld's local-exec code looks (tp-%#lx)\n",
	    real == lld ? "ok  " : "FAIL", (void *)real, (long)(tp - lld));
	if (real != lld) {
		say("orbsdk-libc: tls layout differs; stopping before anything allocates\n");
		_exit(3);
	}
}

/* --- a large TLS block, per thread ------------------------------------------------------------- */
//
// ⚠ WHY A BIG BLOCK, AND WHY FROM A SECOND THREAD. RetroArch's PT_TLS is 0x2370 bytes — Mesa alone
// puts a 4 KiB __thread buffer in it — and it died reading FreeBSD's _ThreadRuneLocale, the variable
// that sits 0x28 below the thread pointer, with a value of 0x1c1: a pointer that is not one. hello's
// own block is 0xa8 bytes and says nothing about that case, so this makes it resemble RetroArch's and
// asks the same question of a thread the program created: is the block the right size, is the image
// copied, and does the C library's own thread-local at the end of it read as zero.
__thread volatile unsigned char tls_bulk[9216];      /* .tbss: keeps tls_probe at image offset 0 */
__thread volatile unsigned long tls_far = 0;
extern __thread const void *_ThreadRuneLocale;       /* FreeBSD's libc, near the end of the block */

struct tls_far_result {
	long          probe_off;   /* &tls_probe - tp */
	long          far_off;     /* &tls_far - tp */
	unsigned long far_value;   /* what this thread reads back after writing */
	const void   *rune;        /* _ThreadRuneLocale, which no-one has set: expected 0 */
	int           casecmp;     /* strcasecmp through the locale that pointer leads to */
	unsigned char bulk_first;  /* .tbss must arrive zero in every thread */
};

static void
tls_far_read(struct tls_far_result *r)
{
	char *tp;
	__asm__ volatile("movq %%fs:0, %0" : "=r"(tp));
	tls_far = 0x5AFEF00DUL;
	r->probe_off  = (char *)tls_probe - tp;
	r->far_off    = (char *)&tls_far - tp;
	r->far_value  = tls_far;
	r->rune       = _ThreadRuneLocale;
	r->casecmp    = strcasecmp("AbC", "abc");
	r->bulk_first = tls_bulk[0];
}

static void *
tls_far_thread(void *arg)
{
	tls_far_read((struct tls_far_result *)arg);
	return NULL;
}

static void
test_tls_far(void)
{
	struct tls_far_result main_r = {0}, thread_r = {0};
	pthread_t t;
	char d[200];

	tls_far_read(&main_r);
	if (pthread_create(&t, NULL, tls_far_thread, &thread_r) == 0)
		pthread_join(t, NULL);

	snprintf(d, sizeof d,
	         "main tls_far@tp%ld=%#lx rune %p; thread tls_far@tp%ld=%#lx rune %p bulk0 %u casecmp %d",
	         main_r.far_off, main_r.far_value, main_r.rune,
	         thread_r.far_off, thread_r.far_value, thread_r.rune,
	         (unsigned)thread_r.bulk_first, thread_r.casecmp);
	check(thread_r.far_off == main_r.far_off && thread_r.far_value == 0x5AFEF00DUL &&
	      thread_r.rune == NULL && thread_r.bulk_first == 0 && thread_r.casecmp == 0,
	      "a 9 KiB TLS block reads correctly in a created thread", d);
}

static int
cmp_int(const void *a, const void *b)
{
	return *(const int *)a - *(const int *)b;
}

int
main(int argc, char **argv)
{
	char buf[256];
	setvbuf(stdout, NULL, _IOLBF, 0);
	printf("orbsdk-libc: hello from FreeBSD's libc (argc %d, argv[0] \"%s\")\n", argc,
	       argc > 0 && argv[0] ? argv[0] : "(null)");

	check(ctor_ran, "a constructor ran before main", "");

	snprintf(buf, sizeof buf, "%d %5.2f %e %a %s %lld", 42, 3.14159, 1e-300, 1.0, "str", -(1LL << 62));
	check(strcmp(buf, "42  3.14 1.000000e-300 0x1p+0 str -4611686018427387904") == 0, "printf", buf);

	double d = strtod("2.718281828459045", NULL);
	long double ld = strtold("1.5e4000", NULL);
	snprintf(buf, sizeof buf, "%.15g %Lg", d, ld);
	check(d == 2.718281828459045 && ld > 1e3999L, "strtod and strtold", buf);

	snprintf(buf, sizeof buf, "sin %.17g sqrt %.17g exp %.17g pow %.17g lgamma %.17g", sin(1.0),
	         sqrt(2.0), exp(1.0), pow(2.0, 0.5), lgamma(10.5));
	check(fabs(sin(1.0) - 0.8414709848078965) < 1e-15 && sqrt(2.0) == 1.4142135623730951 &&
	      fabs(exp(1.0) - 2.718281828459045) < 1e-15 && fabs(lgamma(10.5) - 13.940625219403763) < 1e-12,
	      "libm", buf);

	int a[] = {5, 3, 9, 1, 7};
	qsort(a, 5, sizeof a[0], cmp_int);
	int key = 7, *hit = bsearch(&key, a, 5, sizeof a[0], cmp_int);
	check(a[0] == 1 && a[4] == 9 && hit == &a[3], "qsort and bsearch", "");

	void *p = NULL;
	int r = posix_memalign(&p, 1 << 16, 1000);
	check(r == 0 && ((uintptr_t)p & 0xffff) == 0, "posix_memalign 64 KiB", "");
	p = realloc(p, 1 << 22);
	check(p != NULL, "realloc to 4 MiB", "");
	free(p);

	test_malloc_threads();
	test_tls_far();

	errno = 0;
	int fd = open("/app0/no-such-file", O_RDONLY);
	snprintf(buf, sizeof buf, "fd %d errno %d (%s)", fd, errno, strerror(errno));
	check(fd == -1 && errno == ENOENT, "open of a missing file sets ENOENT through __error", buf);

	errno = 0;
	char *cwd = getcwd(buf, sizeof buf);
	char d2[96];
	snprintf(d2, sizeof d2, "%s, errno %d", cwd ? cwd : "NULL", errno);
	check(1, "getcwd (reported, not judged; ORB-19)", d2);

	/* What stands on getcwd and fstatat: reported, not judged; orb-86, doc-21. */
	static char path[PATH_MAX];
	errno = 0;
	cwd = getwd(path);
	snprintf(d2, sizeof d2, "%.60s, errno %d", cwd ? cwd : "NULL", errno);
	check(1, "getwd (reported)", d2);
	errno = 0;
	cwd = realpath("eboot.bin", path);
	snprintf(d2, sizeof d2, "%.60s, errno %d", cwd ? cwd : "NULL", errno);
	check(1, "realpath of a relative path (reported)", d2);
	errno = 0;
	cwd = realpath("/app0/eboot.bin", path);
	snprintf(d2, sizeof d2, "%.60s, errno %d", cwd ? cwd : "NULL", errno);
	check(1, "realpath of an absolute path (reported)", d2);
	char *roots[] = { "/app0", NULL };
	errno = 0;
	FTS *tree = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
	int seen = 0, bad = 0, first = 0;
	for (FTSENT *e; tree && (e = fts_read(tree)) != NULL && seen < 1000; ++seen)
		if (e->fts_info == FTS_ERR || e->fts_info == FTS_NS || e->fts_info == FTS_DNR)
			if (bad++ == 0)
				first = e->fts_errno;
	snprintf(d2, sizeof d2, "open %d, %d entries, %d failed, first errno %d", tree != NULL, seen, bad, first);
	check(1, "fts over /app0 (reported)", d2);
	if (tree)
		fts_close(tree);

	struct timespec ts;
	r = clock_gettime(CLOCK_REALTIME, &ts);
	time_t now = ts.tv_sec;
	struct tm tm;
	gmtime_r(&now, &tm);
	strftime(buf, sizeof buf, "%Y-%m-%d %H:%M:%S UTC", &tm);
	check(r == 0 && tm.tm_year >= 124, "clock_gettime and strftime", buf);

	FILE *m = fmemopen(buf, sizeof buf, "w+");
	fprintf(m, "stream %d", 7);
	fflush(m);
	rewind(m);
	int got = 0;
	fscanf(m, "stream %d", &got);
	fclose(m);
	check(got == 7, "fmemopen, fprintf, fscanf", "");

	check(setlocale(LC_ALL, "C") != NULL, "setlocale C", "");

	long pg = sysconf(_SC_PAGESIZE), ncpu = sysconf(_SC_NPROCESSORS_ONLN);
	snprintf(buf, sizeof buf, "page %ld, cpus %ld, getpagesize %d", pg, ncpu, getpagesize());
	check(pg == 16384, "sysconf page size", buf);

	void *mm = mmap(NULL, 1 << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	check(mm != MAP_FAILED && munmap(mm, 1 << 20) == 0, "mmap and munmap 1 MiB", "");

	atexit_ran = atexit(on_exit_handler) == 0;
	printf("orbsdk-libc: %s %d passed, %d failed\n", failed ? "FAIL" : "PASS", passed, failed);
	return failed ? 1 : 0;
}

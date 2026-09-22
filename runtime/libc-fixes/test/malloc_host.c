/* orbis_malloc.c on the host: malloc, realloc and free from several threads, every block filled with
 * its owner's pattern and checked before it is resized or freed. tests/libc-fixes/check.sh builds it
 * with the allocator's names prefixed om_, so the host's own malloc is untouched. ORB-50. */
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

void *om_malloc(size_t);
void *om_realloc(void *, size_t);
void  om_free(void *);

/* The kernel side the allocator expects: anonymous mappings, no mremap, a no-op madvise. */
void *__mmap(void *a, size_t n, int p, int f, int fd, off_t o) { return mmap(a, n, p, f, fd, o); }
int   __munmap(void *a, size_t n) { return munmap(a, n); }
void *__mremap(void *a, size_t o, size_t n, int f, ...) { (void)a; (void)o; (void)n; (void)f; errno = ENOSYS; return MAP_FAILED; }
int   __madvise(void *a, size_t n, int adv) { (void)a; (void)n; (void)adv; return 0; }
void *__expand_heap(size_t *pn)
{
	size_t n = (*pn + 16383) & ~(size_t)16383;
	void *p = mmap(0, n, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANON, -1, 0);
	if (p == MAP_FAILED) return 0;
	*pn = n;
	return p;
}

enum { THREADS = 6, SLOTS = 256, ROUNDS = 200000 };
static volatile int failed;

static uint32_t rnd(uint32_t *s) { *s ^= *s << 13; *s ^= *s >> 17; *s ^= *s << 5; return *s; }
static size_t pick(uint32_t *s)
{
	uint32_t r = rnd(s) % 100;
	if (r < 70) return 1 + rnd(s) % 256;
	if (r < 97) return 1 + rnd(s) % 16384;
	return 200000 + rnd(s) % 100000;   /* around musl's mmap threshold */
}
static int intact(const unsigned char *p, size_t n, unsigned char v)
{
	for (size_t i = 0; i < n; i++) if (p[i] != v) return 0;
	return 1;
}

static void *worker(void *arg)
{
	unsigned char tag = (unsigned char)(uintptr_t)arg;
	uint32_t seed = 0x9e3779b9u * (tag + 1);
	unsigned char *blk[SLOTS] = {0};
	size_t len[SLOTS] = {0};
	for (int r = 0; r < ROUNDS && !failed; r++) {
		int i = rnd(&seed) % SLOTS;
		unsigned char v = (unsigned char)(tag * 16 + i % 16);
		if (!blk[i]) {
			len[i] = pick(&seed);
			if (!(blk[i] = om_malloc(len[i]))) { failed = 1; break; }
			memset(blk[i], v, len[i]);
		} else if (rnd(&seed) % 2) {
			if (!intact(blk[i], len[i], v)) { fprintf(stderr, "thread %d: block overwritten before realloc\n", tag); failed = 1; break; }
			size_t n = pick(&seed);
			unsigned char *q = om_realloc(blk[i], n);
			if (!q) { failed = 1; break; }
			if (!intact(q, n < len[i] ? n : len[i], v)) { fprintf(stderr, "thread %d: realloc lost the contents\n", tag); failed = 1; break; }
			memset(q, v, n);
			blk[i] = q; len[i] = n;
		} else {
			if (!intact(blk[i], len[i], v)) { fprintf(stderr, "thread %d: block overwritten before free\n", tag); failed = 1; break; }
			om_free(blk[i]); blk[i] = 0;
		}
	}
	for (int i = 0; i < SLOTS; i++) om_free(blk[i]);
	return 0;
}

int main(void)
{
	pthread_t t[THREADS];
	for (int i = 0; i < THREADS; i++) pthread_create(&t[i], 0, worker, (void *)(uintptr_t)(i + 1));
	for (int i = 0; i < THREADS; i++) pthread_join(t[i], 0);
	puts(failed ? "FAILED" : "ok");
	return failed;
}

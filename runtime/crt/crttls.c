/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * A module's thread-local variables, kept by the module itself. The console's loader gives a new module the block of an
 * unloaded one, with its values and its size. See decision-37.
 */
#include <stddef.h>
#include <stdint.h>

int32_t scePthreadKeyCreate(uint32_t *key, void (*destructor)(void *));
int32_t scePthreadKeyDelete(uint32_t key);
void   *scePthreadGetspecific(uint32_t key);
int32_t scePthreadSetspecific(uint32_t key, const void *value);
int32_t sceKernelMapNamedFlexibleMemory(void **address, size_t size, int32_t protection, int32_t flags, const char *name);
int32_t sceKernelMunmap(void *address, size_t size);

/* The linker script's: the first values, their end, and the end with the variables that start as zero. */
extern const char __orbsdk_tls_start[] __attribute__((visibility("hidden")));
extern const char __orbsdk_tls_image_end[] __attribute__((visibility("hidden")));
extern const char __orbsdk_tls_end[] __attribute__((visibility("hidden")));

#define PAGE 0x4000u
/* A destructor of another key may still use the variables, so the block is kept for this many rounds of them. The system
 * makes four. */
#define ROUNDS 3

/* One thread's variables are at the start of a mapping, for their alignment, and this is behind them. */
struct block {
	struct block *next;
	char         *variables;
	int           used;
	int           rounds;
};

static uint32_t      key;
static int           has_key;
static struct block *blocks;

static size_t variables_size(void) { return ((size_t)(__orbsdk_tls_end - __orbsdk_tls_start) + 15) & ~(size_t)15; }
static size_t mapping_size(void) { return (variables_size() + sizeof(struct block) + PAGE - 1) & ~(size_t)(PAGE - 1); }

static void thread_ends(void *variables)
{
	struct block *b = (struct block *)((char *)variables + variables_size());
	if (++b->rounds < ROUNDS && scePthreadSetspecific(key, variables) == 0)
		return;
	__atomic_store_n(&b->used, 0, __ATOMIC_RELEASE);
}

static struct block *new_block(void)
{
	for (struct block *b = __atomic_load_n(&blocks, __ATOMIC_ACQUIRE); b; b = b->next) {
		int unused = 0;
		if (__atomic_compare_exchange_n(&b->used, &unused, 1, 0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
			return b;
	}
	void *mapping = NULL;
	if (sceKernelMapNamedFlexibleMemory(&mapping, mapping_size(), 3 /* read, write */, 0, "module tls") != 0)
		__builtin_trap();
	struct block *b = (struct block *)((char *)mapping + variables_size());
	b->variables = mapping;
	b->used = 1;
	b->next = __atomic_load_n(&blocks, __ATOMIC_RELAXED);
	while (!__atomic_compare_exchange_n(&blocks, &b->next, b, 0, __ATOMIC_RELEASE, __ATOMIC_RELAXED))
		;
	return b;
}

__attribute__((noinline)) static char *first_use(void)
{
	struct block *b = new_block();
	const size_t  image = (size_t)(__orbsdk_tls_image_end - __orbsdk_tls_start), size = variables_size();
	for (size_t i = 0; i < size; i++)
		((volatile char *)b->variables)[i] = i < image ? __orbsdk_tls_start[i] : 0;
	b->rounds = 0;
	if (!has_key || scePthreadSetspecific(key, b->variables) != 0)
		__builtin_trap();
	return b->variables;
}

/* The compiler's call for a thread-local variable. The module number is the loader's, and has no use here. */
struct tls_index {
	uint64_t module;
	uint64_t offset;
};
__attribute__((visibility("hidden"))) void *__tls_get_addr(const struct tls_index *index)
{
	char *variables = scePthreadGetspecific(key);
	if (__builtin_expect(variables == NULL, 0))
		variables = first_use();
	return variables + index->offset;
}

/* crtlib.c: before the first constructor, and after the last destructor. */
__attribute__((visibility("hidden"))) void __orbsdk_tls_begin(void)
{
	has_key = scePthreadKeyCreate(&key, thread_ends) == 0;
}

__attribute__((visibility("hidden"))) void __orbsdk_tls_finish(void)
{
	if (!has_key)
		return;
	scePthreadKeyDelete(key);
	has_key = 0;
	for (struct block *b = blocks, *next; b; b = next) {
		next = b->next;
		sceKernelMunmap(b->variables, mapping_size());
	}
	blocks = NULL;
}

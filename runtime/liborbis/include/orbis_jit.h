/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * Writable and executable memory for a recompiler. The memory is always both: a consumer must not toggle its
 * protection. What the consoles grant, and why it is done this way: doc-40.
 */
#ifndef ORBIS_JIT_H
#define ORBIS_JIT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The unit of a mapping and of a protection. */
#define ORBIS_JIT_GRANULE 0x4000u

/* The memory must be within reach of a 32-bit displacement from this module's code. A request that cannot have that
 * fails; it never gets memory further away. */
#define ORBIS_JIT_NEAR_TEXT 0x1u

/* A block aligned to 64 bytes, or NULL: then the program must use its interpreter. */
void *orbis_jit_alloc(size_t size, unsigned flags);

/* A block at exactly `addr`, a multiple of ORBIS_JIT_GRANULE. NULL when something is mapped there. */
void *orbis_jit_alloc_at(void *addr, size_t size);

/* A block from either function. Any other address is ignored. */
void orbis_jit_free(void *addr);

/* Makes memory that the caller owns executable, such as a static array. 1 when code runs there, 0 when not. The range
 * is rounded outwards to ORBIS_JIT_GRANULE. The first call for a range writes six bytes at its start; a repeated one
 * writes nothing. */
int orbis_jit_protect(void *addr, size_t len);

/* The result for the whole module: -1 nothing asked yet, 0 refused at least once, 1 granted. */
int orbis_jit_state(void);

#ifdef __cplusplus
}
#endif

#endif /* ORBIS_JIT_H */

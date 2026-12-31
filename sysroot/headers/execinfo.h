/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * backtrace(3), which FreeBSD has in a library of its own. Addresses only: a console has no symbols.
 */
#ifndef _EXECINFO_H
#define _EXECINFO_H

#ifdef __cplusplus
extern "C" {
#endif

/* Up to `size` return addresses, innermost first. Returns how many. */
int backtrace(void **buffer, int size);

/* One address in each line. Allocates nothing. */
void backtrace_symbols_fd(void *const *buffer, int size, int fd);

/* An array of strings from malloc(). */
char **backtrace_symbols(void *const *buffer, int size);

#ifdef __cplusplus
}
#endif

#endif /* _EXECINFO_H */

/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * Where the SDK's messages go. Nowhere, until the program gives a function. Set these before the first thread starts.
 */
#ifndef _ORBIS_LOG_H
#define _ORBIS_LOG_H

#include <stdarg.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*orbis_log_fn)(const char *fmt, va_list ap);

void orbis_set_log(orbis_log_fn fn);
void orbis_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
int  orbis_log_enabled(void);

/* For a process that is about to end: the function must have written the line when it returns. Without one, the
 * ordinary function gets these lines. */
void orbis_set_log_fatal(orbis_log_fn fn);
void orbis_log_fatal(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* What happens after a crash is reported; `what` is "terminate" or "signal". The process ends when it returns. */
typedef void (*orbis_fatal_action_fn)(const char *what);
void orbis_set_fatal_action(orbis_fatal_action_fn fn);
void orbis_fatal_action(const char *what);

#ifdef __cplusplus
}
#endif

#endif /* _ORBIS_LOG_H */

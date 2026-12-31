/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A line in the console's log from code that cannot use the program's logger: a constructor in a module, or a process
 * that is about to end. The line is written when the call returns, which takes about 10 ms.
 */
#ifndef ORBIS_REPORT_H__
#define ORBIS_REPORT_H__

#ifdef __cplusplus
extern "C" {
#endif

void orbis_report(const char *tag, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

#ifdef __cplusplus
}
#endif

#endif

/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A PlayStation 4 title's log and its end: the console's log for messages, /data/orbis-<name>.log for a line in each
 * frame, and orbis_log's messages in the same places. Built with the program (runtime/ps4-app). doc-12.
 */
#pragma once

#ifndef PS4_APP_BUILD_STAMP
#define PS4_APP_BUILD_STAMP __DATE__ " " __TIME__
#endif
#define PS4_APP_STAMP PS4_APP_BUILD_STAMP

#ifdef __cplusplus
extern "C" {
#endif

/* First in main(). `app` is the name in the log and in the file's name; `stamp` is PS4_APP_STAMP. */
void ps4_app_init(const char *app, const char *stamp);

/* To the console's log. Takes about 10 ms, so not for a line in each frame. */
void ps4_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* To the file, which starts again at 8 MiB and keeps the part before it as <file>.1. */
void ps4_log_frame(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* To both, for a program that is about to end. */
void ps4_log_fatal(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* Logs `what` and waits until the user closes the title. */
void ps4_idle_forever(const char *what);

#ifdef __cplusplus
}
#endif

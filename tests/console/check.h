// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The parts of the console test, and how they report: one line for each check, "ok" or "FAIL".
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

// One line in the console's log. It allocates nothing.
void say(const char* format, ...) __attribute__((format(printf, 1, 2)));
void check(int good, const char* what);
int checks_failed(void);

void test_libc(void);
void test_cxx(void);
void test_files(void);
void test_signals(void);
void test_threads(void);
void test_network(void);
void test_modules(void);   // PlayStation 4
void test_last(void);      // no thread can be created after this one

#ifdef __cplusplus
}
#endif

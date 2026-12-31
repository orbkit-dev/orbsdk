// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The console test: what the SDK's C and C++ libraries, threads, signals, files and modules do on the hardware. The last
// line, PASS or FAIL, comes from exit(): without it the program did not end as it should. doc-41.
#include "check.h"

#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <unistd.h>

static std::atomic<int> passed{0}, failed{0};

void say(const char* format, ...) {
  char line[400] = "[test] ";
  va_list ap;
  va_start(ap, format);
  vsnprintf(line + 7, sizeof line - 9, format, ap);
  va_end(ap);
  strcat(line, "\n");
  (void)!write(1, line, strlen(line));
}
void check(int good, const char* what) {
  ++(good ? passed : failed);
  say("%s %s", good ? "ok  " : "FAIL", what);
}
int checks_failed() { return failed; }

struct AtExit {
  bool used = false;
  ~AtExit() {
    if (used) say("%s: %d passed, %d failed", failed ? "FAIL" : "PASS", passed.load(), failed.load());
  }
};
static thread_local AtExit at_exit;

int main() {
  say("begin " TEST_BUILD);
  static const struct { const char* name; void (*run)(); } parts[] = {
    {"libc", test_libc}, {"C++", test_cxx}, {"files", test_files}, {"signals", test_signals}, {"threads", test_threads},
    {"network", test_network},
#ifdef __ORBIS__
    {"modules", test_modules},
#endif
    {"last", test_last}};
  for (const auto& part : parts) {
    say("---- %s", part.name);
    part.run();
  }
  at_exit.used = true;
  return checks_failed() != 0;
}

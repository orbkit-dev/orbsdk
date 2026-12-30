// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Does a thread leave nothing behind, on either console: are its thread_local objects destroyed, and does malloc get its
// cache back? doc-33, section 4. The last lines come after main:
// the main thread's own objects are destroyed in exit().
#include <atomic>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <malloc_np.h>
#include <pthread.h>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

#ifdef __PROSPERO__
extern "C" int sceKernelDebugOutText(int channel, const char* text);
#endif

namespace {

std::atomic<int> failures{0}, dropped{0};

__attribute__((format(printf, 1, 2))) void say(const char* format, ...) {
  char line[256] = "[tls] ";
  va_list ap;
  va_start(ap, format);
  vsnprintf(line + 6, sizeof line - 8, format, ap);
  va_end(ap);
  strcat(line, "\n");
#ifdef __PROSPERO__
  sceKernelDebugOutText(0, line);
#else
  (void)!write(1, line, strlen(line));
#endif
}
void check(bool ok, const char* what) {
  if (!ok) failures++;
  say("%s %s (destroyed %d)", ok ? "ok  " : "FAIL", what, dropped.load());
}

struct Counted {
  std::string text;
  ~Counted() { if (!text.empty()) dropped++; }
};
thread_local Counted object;

// Objects are destroyed in the reverse order of their construction.
int order[2], ordered;
struct First  { bool used = false; ~First()  { if (used && ordered < 2) order[ordered++] = 1; } };
struct Second { bool used = false; ~Second() { if (used && ordered < 2) order[ordered++] = 2; } };
thread_local First first;
thread_local Second second;

// A destructor that makes another thread_local object. Each is made at its first use.
Counted& made_late() { thread_local Counted made; return made; }
struct Late { bool used = false; ~Late() { if (used) made_late().text = "made by a destructor"; } };
Late& late() { thread_local Late object_late; return object_late; }

// A value that belongs to a pthread key, read by a destructor.
pthread_key_t key;
int key_seen;
struct ReadsKey { bool used = false; ~ReadsKey() { if (used) key_seen = pthread_getspecific(key) != nullptr; } };
thread_local ReadsKey reads_key;

struct AtExit {
  bool used = false;
  ~AtExit() {
    if (!used) return;
    say("ok   the main thread's object was destroyed in exit()");
    say("done: %d failed", failures.load());
  }
};
thread_local AtExit at_exit;

// What malloc counts as given out and as taken from the system. Both grow when a thread's cache stays behind.
size_t memory(const char* when) {
  uint64_t epoch = 1;
  size_t size = sizeof epoch, allocated = 0, mapped = 0;
  mallctl("epoch", &epoch, &size, &epoch, size);
  size = sizeof allocated;
  const int a = mallctl("stats.allocated", &allocated, &size, nullptr, 0);
  const int b = mallctl("stats.mapped", &mapped, &size, nullptr, 0);
  say("     malloc %s: allocated %zu, mapped %zu (rc %d %d)", when, allocated, mapped, a, b);
  return a == 0 ? allocated : 0;
}

void* leaves_by_pthread_exit(void*) {
  object.text = "pthread_exit";
  pthread_exit(nullptr);
}
void* detached(void* flag) {
  object.text = "detached";
  static_cast<std::atomic<int>*>(flag)->store(1);
  return nullptr;
}

// What pthread_create does with the caller's attributes, when it makes the stack larger and when it fails.
void* own_policy(void* out) {
  int* v = static_cast<int*>(out);
  sched_param p = {};
  v[2] = pthread_getschedparam(pthread_self(), &v[0], &p);
  v[1] = p.sched_priority;
  return nullptr;
}
void attributes() {
  pthread_attr_t a;
  pthread_t t;
  int main_policy = 0, seen[3] = {-1, -1, -1};
  sched_param p = {};
  pthread_getschedparam(pthread_self(), &main_policy, &p);
  const int wanted = p.sched_priority + 1;
  p.sched_priority = wanted;
  pthread_attr_init(&a);
  const int r1 = pthread_attr_setschedpolicy(&a, main_policy);
  const int r2 = pthread_attr_setschedparam(&a, &p);
  const int r3 = pthread_attr_setinheritsched(&a, PTHREAD_EXPLICIT_SCHED);
  const int rc = pthread_create(&t, &a, own_policy, seen);
  if (rc == 0) pthread_join(t, nullptr);
  say("     asked for policy %d priority %d (rc %d %d %d), created %d, has policy %d priority %d (rc %d)",
      main_policy, wanted, r1, r2, r3, rc, seen[0], seen[1], seen[2]);
  check(rc == 0 && seen[1] == wanted, "a thread has the priority its creator chose");
  pthread_attr_destroy(&a);
}
// The last thing this program does with threads: the thread library moves the place for the next stack by the size it
// was asked for, after a failure too, so nothing can be created afterwards.
void impossible_stack() {
  pthread_attr_t a;
  pthread_t t;
  int seen[3];
  pthread_attr_init(&a);
  pthread_attr_setstacksize(&a, size_t(1) << 46);
  const int failed = pthread_create(&t, &a, own_policy, seen);
  say("     a stack of 64 TiB: %d (0x%x)", failed, unsigned(failed));
  check(failed > 0 && failed < 200, "a thread that cannot be made gives an errno");
  pthread_attr_destroy(&a);
}

}  // namespace

int main() {
  say("begin %s", TL_BUILD);
  attributes();

  std::thread([] { object.text = "returns"; }).join();
  check(dropped == 1, "a thread that returns destroys its object once");

  dropped = 0;
  pthread_t t;
  pthread_create(&t, nullptr, leaves_by_pthread_exit, nullptr);
  pthread_join(t, nullptr);
  check(dropped == 1, "a thread that calls pthread_exit does");

  dropped = 0;
  static std::atomic<int> ran{0};
  pthread_create(&t, nullptr, detached, &ran);
  pthread_detach(t);
  for (int i = 0; i < 200 && dropped == 0; ++i) usleep(5000);
  check(ran == 1 && dropped == 1, "a detached thread does");

  std::thread([] { first.used = true; second.used = true; }).join();
  check(ordered == 2 && order[0] == 2 && order[1] == 1, "the order is the reverse of construction");

  dropped = 0;
  std::thread([] { late().used = true; }).join();
  check(dropped == 1, "an object that a destructor makes is destroyed too");

  pthread_key_create(&key, [](void*) {});
  std::thread([] { static int value; pthread_setspecific(key, &value); reads_key.used = true; }).join();
  check(key_seen == 1, "a destructor still sees the value of the thread's pthread key");

  dropped = 0;
  const size_t before = memory("before 400 threads");
  for (int round = 0; round < 50; ++round) {
    if (round == 25) memory("after 200 of them");
    std::vector<std::thread> threads;
    for (int i = 0; i < 8; ++i) threads.emplace_back([] { object.text.assign(4096, 'x'); });
    for (auto& thread : threads) thread.join();
  }
  const size_t after = memory("after 400 threads");
  check(dropped == 400, "400 threads destroy 400 objects");
  check(before != 0 && after < before + 1024 * 1024, "and leave less than 1 MiB in malloc");

  impossible_stack();

  at_exit.used = true;
  say("main returns with %d failed; without a line about exit() the main thread's object is a failure too", failures.load());
  return 0;
}

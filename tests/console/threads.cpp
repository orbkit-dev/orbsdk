// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Threads, clocks and timers: what each thread leaves behind (doc-33, section 4), and what the SDK puts in place of
// libkernel's functions (doc-11, doc-24, doc-40).
#include "check.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <climits>
#include <malloc_np.h>
#include <pthread.h>
#include <pthread_np.h>
#include <signal.h>
#include <string>
#include <sys/cpuset.h>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <time.h>
#include <unistd.h>
#include <vector>

extern "C" uint64_t sceKernelGetProcessTime(void);

namespace {

std::atomic<int> dropped{0};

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
// Eight threads arrive while one of them makes the object, which takes a while.
std::atomic<int> made{0};
struct Slow {
  int value = 0;
  Slow() { usleep(50000); value = 7; ++made; }
};
int slow() { static Slow object_slow; return object_slow.value; }
void one_static() {
  std::atomic<int> right{0};
  std::vector<std::thread> threads;
  for (int i = 0; i < 8; ++i) threads.emplace_back([&] { if (slow() == 7) ++right; });
  for (auto& thread : threads) thread.join();
  check(made == 1 && right == 8, "eight threads make a static object once, and all see it finished");
}

// Half of the time asleep and half at work, so that a clock of the processor's time shows as one.
void clocks() {
  static const struct { clockid_t id; const char* name; } list[] = {
    {CLOCK_REALTIME, "CLOCK_REALTIME"}, {CLOCK_MONOTONIC, "CLOCK_MONOTONIC"}, {CLOCK_MONOTONIC_FAST, "CLOCK_MONOTONIC_FAST"},
    {CLOCK_UPTIME, "CLOCK_UPTIME"}};
  timespec from[4], to[4];
  bool good = true;
  for (int i = 0; i < 4; ++i) good &= clock_gettime(list[i].id, &from[i]) == 0;
  const auto steady = std::chrono::steady_clock::now();
  const uint64_t start = sceKernelGetProcessTime();
  usleep(200000);
  while (sceKernelGetProcessTime() - start < 400000) {}
  const auto steady_us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - steady).count();
  for (int i = 0; i < 4; ++i) {
    good &= clock_gettime(list[i].id, &to[i]) == 0;
    const long us = (to[i].tv_sec - from[i].tv_sec) * 1000000L + (to[i].tv_nsec - from[i].tv_nsec) / 1000;
    say("     %s: %ld us of 400000", list[i].name, us);
    good &= us > 380000 && us < 440000;
  }
  say("     steady_clock: %ld us of 400000", long(steady_us));
  check(good && steady_us > 395000 && steady_us < 420000, "the clocks run at the speed of the console's own");
}

void* own_affinity(void* out) {
  auto* set = static_cast<cpuset_t*>(out);
  CPU_ZERO(set);
  pthread_getaffinity_np(pthread_self(), sizeof(*set), set);
  return nullptr;
}
void affinity() {
  pthread_attr_t a;
  pthread_t t;
  cpuset_t want, seen;
  CPU_ZERO(&want);
  CPU_SET(2, &want);
  pthread_attr_init(&a);
  const int set = pthread_attr_setaffinity_np(&a, sizeof(want), &want);
  const int rc = pthread_create(&t, &a, own_affinity, &seen);
  if (rc == 0) pthread_join(t, nullptr);
  say("     affinity: set %d, created %d, processor 2 %d, processor 0 %d", set, rc, CPU_ISSET(2, &seen) ? 1 : 0, CPU_ISSET(0, &seen) ? 1 : 0);
  check(set == 0 && rc == 0 && CPU_ISSET(2, &seen) && !CPU_ISSET(0, &seen), "a thread runs on the processor its creator chose");
  pthread_attr_destroy(&a);
}

std::atomic<int> ticks{0}, signals{0};
timer_t own_timer;
void timers() {
  itimerspec soon = {{0, 20000000}, {0, 20000000}};
  sigevent by_thread = {}, by_signal = {};
  timer_t t;

  by_thread.sigev_notify = SIGEV_THREAD;
  by_thread.sigev_notify_function = [](sigval) { ++ticks; };
  bool good = timer_create(CLOCK_REALTIME, &by_thread, &t) == 0 && timer_settime(t, 0, &soon, nullptr) == 0;
  usleep(210000);
  good &= timer_delete(t) == 0;
  const int counted = ticks;
  usleep(60000);
  say("     %d calls in 210 ms, %d after the end", counted, ticks - counted);
  check(good && counted >= 8 && counted <= 11 && ticks == counted, "a timer calls its function until it is deleted");

  // More timers than there are places, each deleted by its own function.
  ticks = 0;
  by_thread.sigev_notify_function = [](sigval) { if (timer_delete(own_timer) == 0) ++ticks; };
  soon.it_interval.tv_nsec = 0;
  for (int i = 0; i < 20; ++i) {
    good &= timer_create(CLOCK_REALTIME, &by_thread, &own_timer) == 0 && timer_settime(own_timer, 0, &soon, nullptr) == 0;
    usleep(40000);
  }
  check(good && ticks == 20, "a timer can be deleted by its own function");

  struct sigaction sa = {}, old;
  sa.sa_handler = [](int) { ++signals; };
  sigaction(SIGUSR1, &sa, &old);
  by_signal.sigev_notify = SIGEV_SIGNAL;
  by_signal.sigev_signo = SIGUSR1;
  const int made_rc = timer_create(CLOCK_REALTIME, &by_signal, &t);
  const int made_errno = errno;
  if (made_rc == 0) timer_settime(t, 0, &soon, nullptr);
  for (int i = 0; i < 20 && signals == 0; ++i) usleep(10000);
  if (made_rc == 0) timer_delete(t);
  sigaction(SIGUSR1, &old, nullptr);
  say("     a timer with a signal: %d (errno %d), %d signals", made_rc, made_errno, signals.load());
  check(made_rc == 0 && signals == 1, "a timer sends its signal");
}

// Afterwards no thread can be created: the thread library moves the place for the next stack by the size it
// was asked for, after a failure too.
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


// The smallest stack that the header allows; a condition variable that nothing wakes.
void smallest_stack() {
  static std::atomic<int> ran{0};
  pthread_attr_t a;
  pthread_t t;
  pthread_attr_init(&a);
  const bool good = pthread_attr_setstacksize(&a, PTHREAD_STACK_MIN) == 0
                 && pthread_create(&t, &a, [](void*) -> void* { ran = 1; return nullptr; }, nullptr) == 0;
  if (good) pthread_join(t, nullptr);
  check(good && ran == 1, "a thread runs on the smallest stack");
  pthread_attr_destroy(&a);
}
void condition_variable() {
  std::mutex m;
  std::condition_variable cv;
  std::unique_lock<std::mutex> lock(m);
  const auto start = std::chrono::steady_clock::now();
  const auto status = cv.wait_for(lock, std::chrono::milliseconds(120));
  const auto waited = std::chrono::steady_clock::now() - start;
  check(status == std::cv_status::timeout && waited > std::chrono::milliseconds(110) && waited < std::chrono::milliseconds(200),
        "a wait for a condition variable ends at its time");
  bool ready = false;
  std::thread t([&] { std::lock_guard<std::mutex> l(m); ready = true; cv.notify_one(); });
  cv.wait(lock, [&] { return ready; });
  lock.unlock();
  t.join();
  check(ready, "and when it is woken");
}

}  // namespace

void test_last() { impossible_stack(); }

void test_threads() {
  smallest_stack();
  condition_variable();
  attributes();
  affinity();
  one_static();
  clocks();
  timers();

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
}

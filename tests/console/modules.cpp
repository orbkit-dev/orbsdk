// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Modules that the program loads itself: constructors, libc and libc++ inside one, its thread-local variables in threads
// older and newer than it, unloading, and a module that uses the program's functions. doc-15, decision-23, decision-24.
#include "check.h"

#ifdef __ORBIS__
#include <atomic>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <initializer_list>
#include <pthread.h>
#include <unistd.h>

extern "C" int32_t sceKernelLoadStartModule(const char*, size_t, const void*, uint32_t, void*, void*);
extern "C" int32_t sceKernelStopUnloadModule(int32_t, size_t, const void*, uint32_t, void*, int32_t*);
extern "C" int32_t sceKernelAvailableDirectMemorySize(int64_t, int64_t, size_t, int64_t*, size_t*);
extern "C" int64_t sceKernelGetDirectMemorySize(void);
extern "C" int32_t sceKernelDlsym(int32_t, const char*, void**);

namespace {
int32_t load(const char* path) { return sceKernelLoadStartModule(path, 0, nullptr, 0, nullptr, nullptr); }
bool unload(int32_t handle) {
  int32_t result = 0;
  return sceKernelStopUnloadModule(handle, 0, nullptr, 0, nullptr, &result) == 0;
}
template <class F> F* symbol(int32_t handle, const char* name) {
  void* p = nullptr;
  return sceKernelDlsym(handle, name, &p) == 0 ? reinterpret_cast<F*>(p) : nullptr;
}

void contents() {
  const int32_t h = load("/app0/testmod.prx");
  check(h >= 0, "a module loads");
  if (h < 0) return;
  auto* inits = symbol<int()>(h, "testmod_inits");
  auto* init = symbol<int()>(h, "__orbsdk_module_init");
  auto* text = symbol<const char*()>(h, "testmod_text");
  auto* cxx = symbol<int(char*, int)>(h, "testmod_cxx");
  auto* sink = symbol<void(volatile int*)>(h, "testmod_set_sink");
  check(inits && init && text && cxx && sink, "its functions are found");
  if (!(inits && init && text && cxx && sink)) return;
  const int by_loader = inits();
  init();
  check(by_loader == 11 && inits() == 11, "its constructors ran once");
  check(!strcmp(text(), "module says 42"), "the C library works in it");
  char buf[64] = {};
  cxx(buf, sizeof buf);
  check(!strcmp(buf, "constructed:alphabetagamma"), "libc++ works in it");
  static volatile int destroyed;
  sink(&destroyed);
  check(unload(h) && destroyed == 1, "unloading runs its destructor");
}

// A thread that calls the module when it is asked to.
struct Caller {
  std::atomic<int (*)(unsigned long)> function{nullptr};
  std::atomic<int> result{-1};
  std::atomic<bool> stop{false};
  pthread_t thread;
  static void* run(void* arg) {
    auto& me = *static_cast<Caller*>(arg);
    while (!me.stop) {
      if (auto* f = me.function.exchange(nullptr)) me.result = f(0xBEEF1234UL);
      usleep(1000);
    }
    return nullptr;
  }
  Caller() { pthread_create(&thread, nullptr, run, this); }
  ~Caller() { stop = true; pthread_join(thread, nullptr); }
  int ask(int (*f)(unsigned long)) {
    result = -1;
    function = f;
    for (int i = 0; i < 3000 && result == -1; ++i) usleep(1000);
    return result;
  }
};

void thread_locals() {
  Caller older;
  for (const char* when : {"a module's thread-local variables work in every thread", "and after it was unloaded and loaded again"}) {
    const int32_t h = load("/app0/testmod.prx");
    auto* f = h < 0 ? nullptr : symbol<int(unsigned long)>(h, "testmod_tls_check");
    if (!f) { check(false, when); return; }
    const int here = f(0x11111111UL), before = older.ask(f);
    int after = 0;
    { Caller newer; after = newer.ask(f); }
    const bool gone = unload(h);
    if (here != 7 || before != 7 || after != 7 || !gone) say("     this thread %d, an older one %d, a newer one %d", here, before, after);
    check(here == 7 && before == 7 && after == 7 && gone, when);
  }
}

// A module gets the first values of its thread-local variables, not what an unloaded module left in the same place.
void first_values() {
  Caller older;
  int wrong = 0;
  for (const char* path : {"/app0/fresh24.prx", "/app0/fresh200.prx", "/app0/fresh24.prx", "/app0/fresh24.prx"}) {
    const int32_t h = load(path);
    auto* f = h < 0 ? nullptr : symbol<int(unsigned long)>(h, "fresh_check");
    const int here = f ? f(0) : -1, there = f ? older.ask(f) : -1;
    if (here || there) say("     %s: %d wrong bytes in this thread, %d in an older one", path, here, there);
    wrong |= here | there;
    if (h >= 0) unload(h);
  }
  check(wrong == 0, "a module's thread-local variables start with their first values after another module was unloaded");
}

// The largest free piece of direct memory, where a module's malloc gets its pages.
size_t free_memory() {
  int64_t at = 0;
  size_t  size = 0;
  sceKernelAvailableDirectMemorySize(0, sceKernelGetDirectMemorySize(), 0x4000, &at, &size);
  return size;
}

void memory() {
  const size_t before = free_memory();
  int loads = 0;
  for (; loads < 40; ++loads) {
    const int32_t h = load("/app0/testmod.prx");
    auto* f = h < 0 ? nullptr : symbol<int()>(h, "testmod_keep_memory");
    const bool good = f && f();
    if (h >= 0) unload(h);
    if (!good) break;
  }
  const size_t after = free_memory();
  say("     %d loads; free before %zu MiB, after %zu MiB", loads, before >> 20, after >> 20);
  check(loads == 40 && after + (1 << 20) >= before, "unloading a module gives its memory back");
}

// The same through dlopen.
void posix() {
  void* h = dlopen("/app0/testmod.prx", RTLD_LAZY | RTLD_LOCAL);
  if (!h) say("     %s", dlerror());
  check(h != nullptr, "dlopen");
  if (!h) return;
  auto* text = reinterpret_cast<const char* (*)()>(dlsym(h, "testmod_text"));
  auto* sink = reinterpret_cast<void (*)(volatile int*)>(dlsym(h, "testmod_set_sink"));
  check(text && sink && !strcmp(text(), "module says 42"), "dlsym");
  check(!dlerror() && !dlsym(h, "no_such_function") && dlerror() && !dlerror(), "dlerror tells of one failure once");
  Dl_info info = {};
  check(dladdr(reinterpret_cast<void*>(text), &info) && !strcmp(info.dli_fname, "/app0/testmod.prx"), "dladdr of a module's function");
  check(dladdr(reinterpret_cast<void*>(&test_modules), &info) && !strcmp(info.dli_fname, "/app0/eboot.bin"), "dladdr of the program's");
  static volatile int destroyed;
  if (sink) sink(&destroyed);
  const bool same = dlopen("/app0/testmod.prx", RTLD_LAZY) == h;
  check(same && dlclose(h) == 0 && destroyed == 0 && dlclose(h) == 0 && destroyed == 1, "the last dlclose unloads it");
  check(!dlopen("/app0/no-such-module.prx", RTLD_LAZY) && dlerror(), "dlopen of a missing file");
}

void imports() {
  const int32_t h = load("/app0/importer.prx");
  auto* f = h < 0 ? nullptr : symbol<int(char*, int)>(h, "importer_host");
  char buf[96] = {};
  check(f && f(buf, sizeof buf) == 3, "a module uses a function and an object of the program");
  if (h >= 0) unload(h);
}
}  // namespace

void test_modules() {
  contents();
  thread_locals();
  first_values();
  memory();
  posix();
  imports();
}
#endif

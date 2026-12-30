// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// See include/orbis_thread.h.
#include <orbis_thread.h>

#include <orbis_log.h>

#include <execinfo.h>
#include <pthread.h>
#include <pthread_np.h>
#include <errno.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>
#include <string.h>

#include <atomic>

// libkernel's own creator, which the SDK's pthread_create (0xda78) is itself a wrapper over. Calling
// it directly is what lets this file define pthread_create without recursing into itself.
extern "C" int scePthreadCreate(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *,
                                const char *);

namespace {

// Failures of the ScePthread internal pool (technote 235), which backs attrs as well as threads. An
// attr is taken first, so its failures lead. Reported at powers of two: the failing case repeats
// thousands of times a second.
std::atomic<unsigned long> g_createFailed{0};
std::atomic<unsigned long> g_attrFailed{0};

bool powerOfTwo(unsigned long n) {
  return n!=0 && (n & (n-1))==0;
  }

void reportPoolFailure(const char* what, int rc, unsigned long n) {
  if(!powerOfTwo(n) || orbis_log_enabled()==0)
    return;

  // ⚠ ADDRESSES, AND THEY ARE THE POINT. There is no symbolisation on this console; the port logs
  // each module's base as it loads and ps4/symbolise.py resolves these against the ELFs. Skipped
  // frames: this function and the interposer that called it.
  void* frames[10];
  const int nf = orbis_unwind_collect(frames,10,2);

  char   callers[10*20+1];
  size_t at = 0;
  callers[0] = '\0';
  for(int i=0; i<nf; i++) {
    const int n2 = snprintf(callers+at,sizeof(callers)-at,"%s%p",(i!=0) ? " " : "",frames[i]);
    // snprintf reports what it WOULD have written, so a truncated write must stop the loop rather
    // than advance past the end of the buffer.
    if(n2<0 || (size_t)n2>=sizeof(callers)-at)
      break;
    at += (size_t)n2;
    }

  orbis_log("thread pool FAILURE: %s returned %d - %lu %s failure(s) so far "
            "(%lu attr failure(s), %lu create failure(s)), the ScePthread internal pool, "
            "technote 235. Callers, innermost first: %s",
            what,rc,n,what,
            g_attrFailed.load(std::memory_order_relaxed),
            g_createFailed.load(std::memory_order_relaxed),
            callers);
  }

// The size a thread that did not choose should get. Resolved once, on first use, because the env
// file that can override it is applied by the title early but not necessarily before the first
// thread exists.
//
// Every thread that did not choose gets what the MAIN thread has. Not configurable: a knob here
// could only point down, and down is a guard page.
std::atomic<size_t> g_floor{~size_t(0)};   // ~0 means "not resolved yet"

size_t mainThreadStack();

size_t resolveFloor() {
  size_t v = g_floor.load(std::memory_order_relaxed);
  if(v!=~size_t(0))
    return v;

  v = mainThreadStack();

  // A floor below the platform's own default would be a downgrade, and one below PTHREAD_STACK_MIN
  // is not a stack at all. Either means the read failed, and doing nothing is the safe answer.
  if(v!=0 && v<size_t(PTHREAD_STACK_MIN))
    v = 0;

  g_floor.store(v,std::memory_order_relaxed);
  return v;
  }

// What a live thread actually got. pthread_attr_get_np is libkernel's (0xd88e); it fills an attr
// that must already be initialised, which is why init comes first here and not inside the caller.
size_t stackOfSelf(int* rcOut) {
  pthread_attr_t a;
  size_t         sz = 0;

  const int rcInit = pthread_attr_init(&a);
  if(rcInit!=0) {
    reportPoolFailure("pthread_attr_init",rcInit,
                      g_attrFailed.fetch_add(1,std::memory_order_relaxed)+1);
    *rcOut = rcInit;
    return 0;
    }

  const int rcGet = pthread_attr_get_np(pthread_self(),&a);
  if(rcGet==0)
    *rcOut = pthread_attr_getstacksize(&a,&sz);
  else
    *rcOut = rcGet;

  pthread_attr_destroy(&a);
  return sz;
  }

// ------------------------------------------------------------------ the alternate signal stack
//
// See the block in the header for why this is carved out of the thread's own stack rather than
// allocated. A new thread does not inherit its creator's alternate stack (measured: ss_flags 4,
// SS_DISABLE, on the first worker thread), so every thread installs its own.
constexpr size_t kAltStackSize = 64*1024;

// Four times the alternate stack. A thread that cannot spare a quarter of itself is left alone.
constexpr size_t kAltStackMinThreadStack = 4*kAltStackSize;

struct StartArg {
  void* (*fn)(void*);
  void*   arg;
  };

// ⚠ noinline AND NOT MERELY A HINT. The 64 KiB array below must live in a frame that is created
// once, at the base of this thread, and stays until the thread body returns. Inlined into the
// trampoline it would still work; inlined into something the compiler decided to duplicate it
// might not, and the cost of being explicit is nothing.
__attribute__((noinline))
void* runOnItsOwnAltStack(void* (*fn)(void*), void* arg) {
  // ⚠ THE HANDLER ENTERS AT ss_sp + ss_size AND GROWS DOWN, so this array is the whole region the
  // signal frame will ever touch, and it sits above every frame `fn` will push.
  alignas(16) char alt[kAltStackSize];

  // ⚠ TOUCHED ONCE, BECAUSE THE KERNEL WILL WRITE HERE WHILE DELIVERING A SIGNAL AND THAT IS THE
  // ONE MOMENT A PAGE FAULT MUST NOT BE NEEDED. The frame above was made with a single `sub rsp`,
  // which skips over every page it crosses, and nothing between here and the handler reads or
  // writes the array. Four stores - the page here is 16 KiB (orbis_mmap.cpp:24) and this is 64 KiB
  // - make the region resident before it is ever handed to the kernel. INFERRED that it matters:
  // the thread stack IS mapped by scePthreadCreate, so a fault would very likely be serviced
  // normally; four stores is a cheaper way to not depend on that than an experiment would be.
  for(size_t i=0; i<sizeof(alt); i+=16*1024)
    static_cast<volatile char*>(alt)[i] = 0;
  static_cast<volatile char*>(alt)[sizeof(alt)-1] = 0;

  stack_t ss;
  ss.ss_sp    = alt;
  ss.ss_size  = sizeof(alt);
  ss.ss_flags = 0;
  sigaltstack(&ss,nullptr);

  void* r = fn(arg);

  // ⚠ THIS IS NOT DECORATION. Without it the call above is a candidate for a tail call, which
  // would pop this frame - and the kernel's td_sigstk still points into it - before `fn` runs.
  // The barrier keeps `alt` live across the call and forbids the tail call outright.
  __asm__ __volatile__("" :: "r"(alt) : "memory");

  // Deliberately NOT disabled again on the way out. The thread is about to stop existing and
  // td_sigstk goes with it, so there is nothing to dangle; and a crash during teardown is better
  // reported on a stack that is still mapped than on one that is not.
  return r;
  }

// The end of a thread: the destructors of its thread_local objects, then malloc's cache of the thread. FreeBSD's
// libthr calls both; libkernel, whose threads these are, does not know them. A key's destructor runs after a return
// and after pthread_exit (doc-33, section 4).
extern "C" void __cxa_thread_call_dtors(void);
extern "C" void _malloc_thread_cleanup(void);
void atThreadEnd(void*) {
  __cxa_thread_call_dtors();
  _malloc_thread_cleanup();   // malloc still works after it, without a cache
  }
pthread_key_t  g_endKey;
pthread_once_t g_endOnce = PTHREAD_ONCE_INIT;
bool           g_endReady;

void watchThreadEnd() {
  pthread_once(&g_endOnce,[]{ g_endReady = pthread_key_create(&g_endKey,atThreadEnd)==0; });
  if(g_endReady)
    pthread_setspecific(g_endKey,&g_endKey);
  }

void* threadTrampoline(void* p) {
  StartArg* sa                = static_cast<StartArg*>(p);
  void*   (*fn)(void*)        = sa->fn;
  void*     arg               = sa->arg;
  free(sa);
  watchThreadEnd();

  // The ground truth rather than what the creator asked for: the interposer may have raised the
  // request, refused to, or stood down entirely. pthread_attr_get_np on self is measured working on
  // this console.
  int          rc = 0;
  const size_t sz = stackOfSelf(&rc);

  if(rc==0 && sz>=kAltStackMinThreadStack)
    return runOnItsOwnAltStack(fn,arg);

  return fn(arg);
  }

// scePthreadCreate, plus the one thing a trampoline adds: a payload to free when the thread that
// was going to free it never starts.
int createThread(pthread_t* thread, const pthread_attr_t* attr,
                 void* (*entry)(void*), void* entryArg, StartArg* sa) {
  const int rc = scePthreadCreate(thread,attr,entry,entryArg,"orbis");
  if(rc!=0) {
    // The payload the thread that never started was going to free.
    if(sa!=nullptr)
      free(sa);
    reportPoolFailure("scePthreadCreate",rc,
                      g_createFailed.fetch_add(1,std::memory_order_relaxed)+1);
    }
  // libkernel's own form of an errno; pthread_create returns the errno.
  return (unsigned(rc)>>16)==0x8002u ? (rc & 0xffff) : rc;
  }

// What the caller chose, except the stack. The affinity is not here: nobody has measured what an attr without one
// reads as on the console, and a wrong mask would make the creation fail.
void copyAttributes(pthread_attr_t* to, const pthread_attr_t* from) {
  int         n     = 0;
  size_t      guard = 0;
  sched_param param = {};
  if(pthread_attr_getdetachstate(from,&n)==0)     pthread_attr_setdetachstate(to,n);
  if(pthread_attr_getguardsize(from,&guard)==0)   pthread_attr_setguardsize(to,guard);
  if(pthread_attr_getschedpolicy(from,&n)==0)     pthread_attr_setschedpolicy(to,n);
  if(pthread_attr_getschedparam(from,&param)==0)  pthread_attr_setschedparam(to,&param);
  if(pthread_attr_getinheritsched(from,&n)==0)    pthread_attr_setinheritsched(to,n);
  }

}

namespace {

size_t mainThreadStack() {
  int          rc = 0;
  const size_t sz = stackOfSelf(&rc);
  return (rc==0) ? sz : 0;
  }

}

size_t orbis::threadStackFloor() {
  return resolveFloor();
  }

// ------------------------------------------------------------------ the interposer
//
// ⚠ THIS DEFINITION WINS OVER libkernel's, and that is a linker rule rather than a trick: a symbol
// defined in an object file is preferred to one from a shared library. Measured on a throwaway
// project before it was relied on here - the link succeeds, and the caller's call lands on this
// function rather than on libkernel.so:0xda78.
//
// ⚠ IT MUST BE FORCED INTO THE LINK, BECAUSE NOTHING REFERENCES IT. Every caller already has
// pthread_create resolved from libkernel unless this object is in the link, and an archive member
// nobody references is an archive member the linker drops. The forcing is -Wl,-u,pthread_create in
// orbis-exe.cfg and orbis-module.cfg (scripts/build-sysroot.sh's OVERRIDE list, decision-20), not
// --whole-archive: no archive has been taken whole since the musl overlay left (ORB-57).
// A libc whose locks are real from the first instruction is the C library's business, not this
// file's: FreeBSD's libc takes its locks while __isthreaded is non-zero, and orbsdk's libc sets that
// at startup because every thread here starts through libkernel and never through the libc
// (runtime/libc/patches/0001-isthreaded-from-the-start.patch, ORB-57). musl's __libc.threads_minus_1,
// which this file used to raise, went with musl (ORB-58).
extern "C" int pthread_create(pthread_t* thread, const pthread_attr_t* attr,
                              void* (*start)(void*), void* arg) {
  // ⚠ THE TRAMPOLINE IS INSTALLED FIRST AND FOR EVERY PATH BELOW, INCLUDING THE ONE THAT RAISES
  // NOTHING. The stack floor and the alternate signal stack are separate questions: a caller that
  // chose its own 8 MB stack wants no interference with the size and still wants an overflow on
  // that thread to be reportable. The only reason to skip is a stack too small to spare 64 KiB,
  // and that is decided inside the trampoline where the real size is knowable.
  //
  // Two pointers do not fit in one, so the payload is malloc'd and freed by the thread itself on
  // its first instruction - or by createThread() when the thread never starts. If the malloc
  // fails, the caller's start routine is used unchanged: an interposer that cannot do its extra
  // job must still do the original one.
  StartArg* sa                = static_cast<StartArg*>(malloc(sizeof(StartArg)));
  void*   (*entry)(void*)     = start;
  void*     entryArg          = arg;
  if(sa!=nullptr) {
    sa->fn   = start;
    sa->arg  = arg;
    entry    = &threadTrampoline;
    entryArg = sa;
    }

  const size_t floor = resolveFloor();
  if(floor==0)
    return createThread(thread,attr,entry,entryArg,sa);

  // What did the caller ask for? A fresh attr reports the platform default here (65536, measured),
  // so this cannot distinguish "asked for the default" from "asked for nothing" - see the header for
  // why overriding both is the right call.
  size_t want = 0;
  if(attr!=nullptr && pthread_attr_getstacksize(attr,&want)!=0)
    want = 0;

  void*  stack     = nullptr;   // the caller's own memory cannot be made larger
  size_t stackSize = 0;
  if(attr!=nullptr && pthread_attr_getstack(attr,&stack,&stackSize)!=0)
    stack = nullptr;

  if(want>=floor || stack!=nullptr)
    return createThread(thread,attr,entry,entryArg,sa);

  // Raise it. The caller's attr is const and may be reused for other threads, so the change goes on
  // a copy that lives exactly as long as this call.
  pthread_attr_t raised;
  const int rcAttr = pthread_attr_init(&raised);
  if(rcAttr!=0) {
    reportPoolFailure("pthread_attr_init",rcAttr,
                      g_attrFailed.fetch_add(1,std::memory_order_relaxed)+1);
    return createThread(thread,attr,entry,entryArg,sa);
    }

  if(attr!=nullptr)
    copyAttributes(&raised,attr);

  const int rcSet = pthread_attr_setstacksize(&raised,floor);
  const int rc    = (rcSet==0) ? createThread(thread,&raised,entry,entryArg,sa)
                               : createThread(thread,attr,entry,entryArg,sa);
  pthread_attr_destroy(&raised);
  return rc;
  }

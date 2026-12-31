// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// pthread_create, with what libkernel's threads do not have: a stack of the main thread's size, a signal stack, and
// the C and C++ libraries' work at the end of a thread. doc-8, doc-33 section 4.
#include <orbis_log.h>
#include <orbis_unwind.h>

#include <errno.h>
#include <pthread.h>
#include <pthread_np.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/cpuset.h>

#include <atomic>

extern "C" {
int  scePthreadCreate(pthread_t*, const pthread_attr_t*, void* (*)(void*), void*, const char*);
void __cxa_thread_call_dtors(void);
void _malloc_thread_cleanup(void);
}

namespace {

constexpr size_t MainStack     = 2*1024*1024;   // the console's default for every other thread is 64 KiB
constexpr size_t SignalStack   = 64*1024;
constexpr size_t MinStackSplit = 4*SignalStack; // a smaller stack is left alone
constexpr size_t Page          = 0x4000;

struct Start {
  void* (*fn)(void*);
  void*   arg;
  };

pthread_key_t  endKey;
pthread_once_t endOnce = PTHREAD_ONCE_INIT;
bool           endKeyMade;

// A key's destructor, so it runs after a return and after pthread_exit.
void atThreadEnd(void*) {
  __cxa_thread_call_dtors();
  _malloc_thread_cleanup();     // malloc still works after it, without a cache
  }

void watchThreadEnd() {
  pthread_once(&endOnce,[]{ endKeyMade = pthread_key_create(&endKey,atThreadEnd)==0; });
  if(endKeyMade)
    pthread_setspecific(endKey,&endKey);
  }

size_t stackOfSelf() {
  pthread_attr_t a;
  size_t         size = 0;
  if(pthread_attr_init(&a)!=0)
    return 0;
  if(pthread_attr_get_np(pthread_self(),&a)!=0 || pthread_attr_getstacksize(&a,&size)!=0)
    size = 0;
  pthread_attr_destroy(&a);
  return size;
  }

// The signal stack is at the base of the thread's own stack: a stack overflow cannot reach it, and it is gone with
// the thread. Its pages are touched, because the kernel writes there while it delivers a signal.
__attribute__((noinline)) void* runWithSignalStack(const Start& s) {
  alignas(16) char stack[SignalStack];
  for(size_t i=0; i<sizeof(stack); i+=Page)
    static_cast<volatile char*>(stack)[i] = 0;
  static_cast<volatile char*>(stack)[sizeof(stack)-1] = 0;

  stack_t ss  = {};
  ss.ss_sp    = stack;
  ss.ss_size  = sizeof(stack);
  sigaltstack(&ss,nullptr);

  void* r = s.fn(s.arg);
  __asm__ __volatile__("" :: "r"(stack) : "memory");   // no tail call: this frame must outlive fn
  return r;
  }

void* run(void* p) {
  const Start s = *static_cast<Start*>(p);
  free(p);
  watchThreadEnd();
  return stackOfSelf()>=MinStackSplit ? runWithSignalStack(s) : s.fn(s.arg);
  }

// The kernel's thread pool is a fixed size, and a program that meets its end tends to try again at once, so failure
// number 1, 2, 4, 8... is logged, with the callers' addresses.
void logFailure(int rc) {
  static std::atomic<unsigned> failures{0};
  const unsigned n = failures.fetch_add(1,std::memory_order_relaxed)+1;
  if((n & (n-1))!=0)
    return;
  void*     frames[8];
  char      callers[8*20+1] = {};
  const int count = orbis_unwind_collect(frames,8,2);
  for(int i=0, at=0; i<count; ++i)
    at += snprintf(callers+at,sizeof(callers)-size_t(at)," %p",frames[i]);
  orbis_log("threads: scePthreadCreate failed with 0x%08x, failure %u; called from%s",unsigned(rc),n,callers);
  }

int create(pthread_t* thread, const pthread_attr_t* attr, void* (*fn)(void*), void* arg) {
  Start* s = static_cast<Start*>(malloc(sizeof(Start)));
  if(s==nullptr)
    return EAGAIN;
  *s = {fn,arg};
  const int rc = scePthreadCreate(thread,attr,run,s,"orbis");
  if(rc==0)
    return 0;
  free(s);
  logFailure(rc);
  return (unsigned(rc)>>16)==0x8002u ? (rc & 0xffff) : rc;
  }

// Everything but the stack. "to" is new. A set of processors that nobody chose reads as all of them, and the kernel refuses
// a thread that asks for that, so only a set that differs from a new attr's is copied. doc-8.
void copyAttributes(pthread_attr_t* to, const pthread_attr_t* from) {
  int         n     = 0;
  size_t      guard = 0;
  sched_param param = {};
  cpuset_t    cpus, unset;
  if(pthread_attr_getdetachstate(from,&n)==0)    pthread_attr_setdetachstate(to,n);
  if(pthread_attr_getguardsize(from,&guard)==0)  pthread_attr_setguardsize(to,guard);
  if(pthread_attr_getschedpolicy(from,&n)==0)    pthread_attr_setschedpolicy(to,n);
  if(pthread_attr_getschedparam(from,&param)==0) pthread_attr_setschedparam(to,&param);
  if(pthread_attr_getinheritsched(from,&n)==0)   pthread_attr_setinheritsched(to,n);
  if(pthread_attr_getaffinity_np(from,sizeof(cpus),&cpus)==0 && pthread_attr_getaffinity_np(to,sizeof(unset),&unset)==0 &&
     CPU_CMP(&cpus,&unset)!=0)
    pthread_attr_setaffinity_np(to,sizeof(cpus),&cpus);
  }

// A new attr reads as the console's 64 KiB, so a program that wants 64 KiB and one that did not choose look alike.
// Both get the larger stack.
bool needsLargerStack(const pthread_attr_t* attr) {
  if(attr==nullptr)
    return true;
  void*  own  = nullptr;
  size_t size = 0;
  if(pthread_attr_getstack(attr,&own,&size)==0 && own!=nullptr)
    return false;
  return pthread_attr_getstacksize(attr,&size)!=0 || size<MainStack;
  }

}

extern "C" int pthread_create(pthread_t* thread, const pthread_attr_t* attr, void* (*fn)(void*), void* arg) {
  pthread_attr_t larger;
  if(!needsLargerStack(attr) || pthread_attr_init(&larger)!=0)
    return create(thread,attr,fn,arg);
  if(attr!=nullptr)
    copyAttributes(&larger,attr);
  const bool ok = pthread_attr_setstacksize(&larger,MainStack)==0;
  const int  rc = create(thread,ok ? &larger : attr,fn,arg);
  pthread_attr_destroy(&larger);
  return rc;
  }

// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The POSIX timers. SIGEV_THREAD is delivered by a thread of ours, because the kernel has no such mode;
// every other timer goes to libkernel's ktimer_* calls. doc-24.
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <time.h>

#include <cstdint>

// The kernel's timer calls, exported by libkernel and declared by no header.
extern "C" {
int ktimer_create(clockid_t, struct sigevent*, int*);
int ktimer_settime(int, int, const struct itimerspec*, struct itimerspec*);
int ktimer_gettime(int, struct itimerspec*);
int ktimer_getoverrun(int);
int ktimer_delete(int);
}

namespace {

// Every SIGEV_THREAD timer costs a thread, so their number is bounded.
constexpr unsigned MaxTimers = 8;

struct Slot {
  bool            used     = false;
  bool            stop     = false;
  bool            detached = false;            // deleted by its own callback: the thread frees the slot
  bool            armed    = false;
  int             kernelId = -1;               // a SIGEV_NONE timer, for timer_gettime and timer_getoverrun
  void          (*notify)(union sigval) = nullptr;
  union sigval    value{};
  pthread_t       thread{};
  pthread_mutex_t lock     = PTHREAD_MUTEX_INITIALIZER;
  pthread_cond_t  cond     = PTHREAD_COND_INITIALIZER;
  struct timespec deadline{};                  // absolute, CLOCK_REALTIME
  struct timespec interval{};
  };

Slot            slots[MaxTimers];
pthread_mutex_t slotsLock = PTHREAD_MUTEX_INITIALIZER;

// A timer_t is a pointer into the table for a SIGEV_THREAD timer, and the kernel's id for the rest.
Slot* slotOf(timer_t t) {
  const uintptr_t p = reinterpret_cast<uintptr_t>(t);
  const uintptr_t b = reinterpret_cast<uintptr_t>(slots);
  return p>=b && p<b+sizeof(slots) ? reinterpret_cast<Slot*>(p) : nullptr;
  }

int     idOf(timer_t t)  { return int(reinterpret_cast<intptr_t>(t)); }
timer_t handleOf(int id) { return reinterpret_cast<timer_t>(intptr_t(id)); }

Slot* takeSlot() {
  Slot* free = nullptr;
  pthread_mutex_lock(&slotsLock);
  for(Slot& s:slots)
    if(!s.used) {
      s.used = true;
      free   = &s;
      break;
      }
  pthread_mutex_unlock(&slotsLock);
  return free;
  }

void freeSlot(Slot& s) {
  pthread_mutex_lock(&slotsLock);
  s.used = false;
  pthread_mutex_unlock(&slotsLock);
  }

bool isZero(const struct timespec& t) { return t.tv_sec==0 && t.tv_nsec==0; }

bool isBefore(const struct timespec& a, const struct timespec& b) {
  return a.tv_sec<b.tv_sec || (a.tv_sec==b.tv_sec && a.tv_nsec<b.tv_nsec);
  }

void add(struct timespec& t, const struct timespec& d) {
  t.tv_sec  += d.tv_sec;
  t.tv_nsec += d.tv_nsec;
  if(t.tv_nsec>=1000000000L) {
    t.tv_sec  += 1;
    t.tv_nsec -= 1000000000L;
    }
  }

void* deliver(void* arg) {
  Slot& s = *static_cast<Slot*>(arg);
  pthread_mutex_lock(&s.lock);
  while(!s.stop) {
    if(!s.armed) {
      pthread_cond_wait(&s.cond,&s.lock);
      continue;
      }
    struct timespec now;
    clock_gettime(CLOCK_REALTIME,&now);
    if(isBefore(now,s.deadline)) {
      pthread_cond_timedwait(&s.cond,&s.lock,&s.deadline);
      continue;
      }
    if(isZero(s.interval))
      s.armed = false; else
      add(s.deadline,s.interval);
    // Without the lock: the callback may set or delete this timer.
    pthread_mutex_unlock(&s.lock);
    s.notify(s.value);
    pthread_mutex_lock(&s.lock);
    }
  const bool detached = s.detached;
  pthread_mutex_unlock(&s.lock);
  if(detached)
    freeSlot(s);
  return nullptr;
  }

}

extern "C" int timer_create(clockid_t clock, struct sigevent* event, timer_t* out) {
  int id = -1;
  if(event==nullptr || event->sigev_notify!=SIGEV_THREAD) {
    if(ktimer_create(clock,event,&id)!=0)
      return -1;
    *out = handleOf(id);
    return 0;
    }
  if(event->sigev_notify_function==nullptr) {
    errno = EINVAL;
    return -1;
    }

  Slot* s = takeSlot();
  if(s==nullptr) {
    errno = EAGAIN;
    return -1;
    }
  struct sigevent none{};
  none.sigev_notify = SIGEV_NONE;
  if(ktimer_create(clock,&none,&id)!=0) {
    freeSlot(*s);
    return -1;
    }
  s->kernelId = id;
  s->notify   = event->sigev_notify_function;
  s->value    = event->sigev_value;
  s->stop     = false;
  s->detached = false;
  s->armed    = false;
  if(pthread_create(&s->thread,nullptr,deliver,s)!=0) {
    ktimer_delete(id);
    freeSlot(*s);
    errno = EAGAIN;
    return -1;
    }
  *out = reinterpret_cast<timer_t>(s);
  return 0;
  }

extern "C" int timer_settime(timer_t t, int flags, const struct itimerspec* in, struct itimerspec* old) {
  Slot* s = slotOf(t);
  if(s==nullptr)
    return ktimer_settime(idOf(t),flags,in,old);

  pthread_mutex_lock(&s->lock);
  const int rc = ktimer_settime(s->kernelId,flags,in,old);
  if(rc==0) {
    s->armed    = !isZero(in->it_value);
    s->interval = in->it_interval;
    s->deadline = in->it_value;
    if((flags & TIMER_ABSTIME)==0) {
      clock_gettime(CLOCK_REALTIME,&s->deadline);
      add(s->deadline,in->it_value);
      }
    pthread_cond_signal(&s->cond);
    }
  pthread_mutex_unlock(&s->lock);
  return rc;
  }

extern "C" int timer_gettime(timer_t t, struct itimerspec* out) {
  const Slot* s = slotOf(t);
  return ktimer_gettime(s!=nullptr ? s->kernelId : idOf(t),out);
  }

extern "C" int timer_getoverrun(timer_t t) {
  const Slot* s = slotOf(t);
  return ktimer_getoverrun(s!=nullptr ? s->kernelId : idOf(t));
  }

extern "C" int timer_delete(timer_t t) {
  Slot* s = slotOf(t);
  if(s==nullptr)
    return ktimer_delete(idOf(t));

  const pthread_t thread = s->thread;
  const bool      self   = pthread_equal(pthread_self(),thread)!=0;
  pthread_mutex_lock(&s->lock);
  const int rc = ktimer_delete(s->kernelId);
  s->stop      = true;
  s->detached  = self;
  pthread_cond_signal(&s->cond);
  pthread_mutex_unlock(&s->lock);
  if(self) {
    pthread_detach(thread);
    return rc;
    }
  pthread_join(thread,nullptr);
  freeSlot(*s);
  return rc;
  }

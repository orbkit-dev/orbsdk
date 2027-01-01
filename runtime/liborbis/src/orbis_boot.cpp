// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The report of a crash. A process that handles its own signal gets no dump from the console, so this says what a dump
// would: the registers, what is mapped there, and who called. doc-34.
#include <orbis_boot.h>

#include <orbis_log.h>
#include <orbis_mmap.h>
#include <orbis_system.h>

#include <pthread.h>
#include <signal.h>
#include <sys/ucontext.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>

namespace {

constexpr int ProtRead = 0x01;

[[noreturn]] void onTerminate() {
  const char* what = "no active exception";
  if(std::exception_ptr p = std::current_exception()) {
    try {
      std::rethrow_exception(p);
      }
    catch(const std::exception& e) {
      orbis_log_fatal("fatal: unhandled exception: %s",e.what());
      orbis_fatal_action("terminate");
      _Exit(1);
      }
    catch(...) {
      what = "not a std::exception";
      }
    }
  orbis_log_fatal("fatal: std::terminate: %s",what);
  orbis_fatal_action("terminate");
  _Exit(1);
  }

const char* signalName(int sig) {
  switch(sig) {
    case SIGSEGV: return "SIGSEGV";
    case SIGBUS:  return "SIGBUS";
    case SIGFPE:  return "SIGFPE";
    case SIGILL:  return "SIGILL";
    case SIGABRT: return "SIGABRT";
    }
  return "?";
  }

bool query(uint64_t addr, SceKernelVirtualQueryInfo& out) {
  std::memset(&out,0,sizeof(out));
  return sceKernelVirtualQuery(reinterpret_cast<const void*>(addr),0,&out,sizeof(out))==0;
  }

// The part of [from, from+size) that starts at `from` and can be read. A fault in the handler would end the report.
size_t readable(uint64_t from, size_t size) {
  SceKernelVirtualQueryInfo q;
  if(!query(from,q) || (orbsdk_region_flags(&q) & ORBSDK_REGION_COMMITTED)==0 || (q.protection & ProtRead)==0)
    return 0;
  return size_t(std::min<uint64_t>(size,q.end-from));
  }

void describe(const char* what, uint64_t addr) {
  SceKernelVirtualQueryInfo q;
  if(!query(addr,q)) {
    orbis_log_fatal("fatal: %s %#llx is not mapped",what,(unsigned long long)addr);
    return;
    }
  const unsigned kind = orbsdk_region_flags(&q);
  orbis_log_fatal("fatal: %s %#llx is in %p-%p, protection %#x, %s memory%s, name %.*s",what,(unsigned long long)addr,
                  reinterpret_cast<void*>(q.start),reinterpret_cast<void*>(q.end),unsigned(q.protection),
                  kind & ORBSDK_REGION_DIRECT ? "direct" : kind & ORBSDK_REGION_FLEXIBLE ? "flexible" : kind & ORBSDK_REGION_STACK ? "stack" : "other",
                  kind & ORBSDK_REGION_COMMITTED ? "" : ", not committed",int(sizeof(q.name)),q.name);
  orbis::MmapDirectSpan s;
  if(orbis::mmapDirectDescribe(reinterpret_cast<const void*>(addr),s) && s.blockFound)
    orbis_log_fatal("fatal: %s is in malloc's memory, in a %s block of %llu KiB",what,s.blockUsed ? "used" : "freed",
                    (unsigned long long)(s.blockSize/1024));
  }

void printCode(uint64_t rip) {
  char          line[3*16+1] = {};
  const uint8_t* p = reinterpret_cast<const uint8_t*>(rip);
  const size_t   n = readable(rip,16);
  for(size_t i=0; i<n; ++i)
    std::snprintf(line+3*i,sizeof(line)-3*i,"%02x ",p[i]);
  if(n!=0)
    orbis_log_fatal("fatal: code at rip: %s",line);
  }

// Programs are built without frame pointers, so the callers are the words on the stack that point into the program.
// Some of them are left over from calls that already returned.
void printCallers(uint64_t rsp) {
  const uint64_t* sp = reinterpret_cast<const uint64_t*>(rsp);
  const size_t    n  = (rsp%8==0) ? readable(rsp,256*sizeof(uint64_t))/sizeof(uint64_t) : 0;
  char            line[6*20+1];
  int             at = 0, found = 0;
  for(size_t i=0; i<n && found<24; ++i) {
    if(sp[i]<0x400000 || sp[i]>=0x800000000)     // the system's modules are above
      continue;
    at += std::snprintf(line+at,sizeof(line)-size_t(at)," %llx",(unsigned long long)sp[i]);
    if(++found%6==0) {
      orbis_log_fatal("fatal: callers:%s",line);
      at = 0;
      }
    }
  if(at!=0)
    orbis_log_fatal("fatal: callers:%s",line);
  }

void onSignal(int sig, siginfo_t* info, void* context) {
  // One report. A second fault in this thread ends the process; another thread that crashes waits for the first.
  static std::atomic<pthread_t> owner{nullptr};
  pthread_t                     none = nullptr;
  if(!owner.compare_exchange_strong(none,pthread_self())) {
    if(pthread_equal(none,pthread_self()))
      _Exit(2);
    for(;;)
      sceKernelUsleep(1000000);
    }

  // si_addr is rip on this kernel, so the address of the data is mc_addr. It is 0 when the processor gave none.
  const mcontext_t& m = static_cast<const ucontext_t*>(context)->uc_mcontext;
  orbis_log_fatal("fatal: %s (%d), code %d, rip %#llx, rsp %#llx, address %#llx, trap %u, error %#llx",signalName(sig),sig,
                  info->si_code,(unsigned long long)m.mc_rip,(unsigned long long)m.mc_rsp,(unsigned long long)m.mc_addr,
                  unsigned(m.mc_trapno),(unsigned long long)m.mc_err);
  describe("rip",uint64_t(m.mc_rip));
  if(m.mc_addr!=0)
    describe("address",uint64_t(m.mc_addr));
  printCode(uint64_t(m.mc_rip));
  printCallers(uint64_t(m.mc_rsp));
  orbis_fatal_action("signal");
  _Exit(2);
  }

}

void orbis::installCrashHandlers() {
  std::set_terminate(onTerminate);

  // The main thread's signal stack, so that a stack overflow can be reported. Other threads get theirs from
  // pthread_create.
  alignas(16) static char stack[64*1024];
  stack_t ss = {};
  ss.ss_sp   = stack;
  ss.ss_size = sizeof(stack);

  struct sigaction sa = {};
  sa.sa_sigaction = onSignal;
  sa.sa_flags     = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&sa.sa_mask);
  bool ok = sigaltstack(&ss,nullptr)==0;
  for(int sig:{SIGSEGV,SIGBUS,SIGFPE,SIGILL,SIGABRT})
    ok &= sigaction(sig,&sa,nullptr)==0;
  if(!ok)
    orbis_log("boot: the crash handlers are not all installed");
  }

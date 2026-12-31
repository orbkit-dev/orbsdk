// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// ucontext_t against the kernel, on either console: a signal handler that reads and changes registers through the
// header, and getcontext, makecontext and swapcontext. doc-34, section 4.
#include "check.h"

#include <signal.h>
#include <sys/ucontext.h>
#include <ucontext.h>
#include <unistd.h>

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {
// --- a handler that repairs the fault through the header ------------------------------------------------------
extern "C" char uc_fault[], uc_after[];
struct Seen {
  int signal;
  uint64_t address, rip, rdi, r15, rsp, fsbase, xmm5, ymm5high;
  long len;
} seen;

void on_fault(int sig, siginfo_t* si, void* p) {
  auto* uc = static_cast<ucontext_t*>(p);
  mcontext_t& m = uc->uc_mcontext;
  seen.signal = sig;
  seen.address = uint64_t(si->si_addr);
  if (uint64_t(m.mc_rip) != uint64_t(uc_fault)) {
    say("FAIL mc_rip is not the faulting instruction; the program cannot go on");
    _exit(1);
  }
  seen.rip = uint64_t(m.mc_rip);
  seen.rdi = uint64_t(m.mc_rdi);
  seen.r15 = uint64_t(m.mc_r15);
  seen.rsp = uint64_t(m.mc_rsp);
  seen.fsbase = uint64_t(m.mc_fsbase);
  seen.len = m.mc_len;
  const char* fp = reinterpret_cast<const char*>(m.mc_fpstate);
  memcpy(&seen.xmm5, fp + 160 + 5 * 16, 8);
  memcpy(&seen.ymm5high, fp + 576 + 5 * 16, 8);
  // What an emulator does: a result in a register, one in the FPU, and on to another instruction.
  m.mc_rax = 0x1234567890abcdef;
  const uint64_t changed = 0x4045000000000000;  // 42.0
  memcpy(const_cast<char*>(fp) + 160 + 5 * 16, &changed, 8);
  m.mc_rip = register_t(uc_after);
}

__attribute__((noinline)) void fault(uint64_t address, uint64_t& rax, uint64_t& xmm, uint64_t& sp) {
  asm volatile(
      "movq $0x5e57, %%rax\n\t"
      "movq %%rax, %%xmm5\n\t"
      "vinsertf128 $1, %%xmm5, %%ymm5, %%ymm5\n\t"
      "movq $0x15, %%r15\n\t"
      "movq %%rsp, %2\n\t"
      ".globl uc_fault\nuc_fault:\n\t"
      "movq (%%rdi), %%rax\n\t"
      "movq $1, %%rax\n\t"
      ".globl uc_after\nuc_after:\n\t"
      "movq %%xmm5, %1\n\t"
      "vzeroupper\n\t"
      : "=&a"(rax), "=&r"(xmm), "=&r"(sp) : "D"(address) : "r15", "xmm5", "memory", "cc");
}

void handler_test(const char* kind, uint64_t address, int want) {
  say("a fault at %s:", kind);
  struct sigaction sa = {};
  sa.sa_sigaction = on_fault;
  sa.sa_flags = SA_SIGINFO;
  sigaction(SIGSEGV, &sa, nullptr);
  sigaction(SIGBUS, &sa, nullptr);
  uint64_t rax = 0, xmm = 0, sp = 0, fs = 0;
  seen = {};
  fault(address, rax, xmm, sp);
  asm("movq %%fs:0, %0" : "=r"(fs));
  signal(SIGSEGV, SIG_DFL);
  signal(SIGBUS, SIG_DFL);
  check(seen.signal == want, "the signal is the expected one");
  check(seen.rdi == address && seen.r15 == 0x15 && seen.rsp == sp, "mc_rdi, mc_r15 and mc_rsp");
  check(seen.len == long(sizeof(mcontext_t)), "mc_len is the header's sizeof(mcontext_t)");
  check(seen.xmm5 == 0x5e57 && seen.ymm5high == 0x5e57, "xmm5 and the upper half of ymm5 in mc_fpstate");
#ifdef __ORBIS__  // the PlayStation 5 has another value there (doc-34)
  check(seen.fsbase == fs, "mc_fsbase is the thread pointer");
#endif
  check(rax == 0x1234567890abcdef, "the program goes on at mc_rip, with the handler's mc_rax");
  check(xmm == 0x4045000000000000, "and with the handler's xmm5");
}

// --- getcontext, makecontext, swapcontext -----------------------------------------------------------------------
void size_test() {
  alignas(64) static unsigned char raw[0x1000];
  memset(raw, 0xaa, sizeof raw);
  const int rc = getcontext(reinterpret_cast<ucontext_t*>(raw));
  size_t end = 0;
  for (size_t i = 0; i < sizeof raw; i++) if (raw[i] != 0xaa) end = i + 1;
  const auto* uc = reinterpret_cast<ucontext_t*>(raw);
  check(rc == 0 && end > 0x100 && end <= sizeof(ucontext_t), "getcontext stays inside the header's ucontext_t");
  check(uc->uc_mcontext.mc_len == long(sizeof(mcontext_t)), "and its mc_len is the header's");
}

ucontext_t home, fibre[2];
alignas(64) char stacks[2][65536];
int trace[8], traced;
double sum;
void body(int id) {
  volatile double x = id + 0.5;
  for (int i = 0; i < 2; i++) {
    if (traced < 8) trace[traced++] = id * 10 + i;
    char here;
    if (&here < stacks[id] || &here >= stacks[id] + sizeof stacks[id]) check(false, "a fibre is on its own stack");
    if (id == 0) swapcontext(&fibre[0], &fibre[1]);
    else if (i == 0) swapcontext(&fibre[1], &fibre[0]);
    x = x + 1;
  }
  sum += x;
}
void fibre_test() {
  for (int i = 0; i < 2; i++) {
    if (getcontext(&fibre[i]) != 0) { check(false, "getcontext"); return; }
    fibre[i].uc_stack.ss_sp = stacks[i];
    fibre[i].uc_stack.ss_size = sizeof stacks[i];
    fibre[i].uc_link = &home;
    makecontext(&fibre[i], reinterpret_cast<void (*)()>(body), 1, i);
  }
  const int rc = swapcontext(&home, &fibre[0]);
  check(rc == 0 && traced == 4 && trace[0] == 0 && trace[1] == 10 && trace[2] == 1 && trace[3] == 11, "two fibres take turns");
  check(sum == 3.5, "a floating-point value survives, and uc_link leads home");
}
}  // namespace

void test_signals() {
  handler_test("an unmapped address", 0x10d10, SIGSEGV);
  handler_test("a non-canonical address", 0xd1d1d1d100000008, SIGBUS);
  size_test();
  fibre_test();
}

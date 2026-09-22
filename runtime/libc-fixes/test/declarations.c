// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* The three names this overlay adds to headers the SDK already ships.
 *
 * Each one is here because a real consumer failed without it, and each is written the way that
 * consumer writes it - through <stdlib.h> rather than <malloc.h>, through the macro rather than the
 * union member. Compiled against the overlay it passes; compiled without it, it must not.
 */
#include <errno.h>
#include <malloc_np.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>

/* dEQP's deMemory.c. ⚠ NOT THROUGH <stdlib.h>, WHICH IS WHERE IT USED TO BE FOUND: musl declared it
   there, FreeBSD declares it in <malloc_np.h>, and jemalloc defines it either way (ORB-58). A port
   that included <stdlib.h> alone and compiled is a port that will not compile here. */
static size_t usable(void *p)
{
    return malloc_usable_size(p);
}

/* dEQP's deTimer.c, filling in a SIGEV_THREAD event. See the warning in include/signal.h: this is a
   compile-time fact and says nothing about whether the console delivers the notification. */
static void arm_event(struct sigevent *ev, void (*fn)(union sigval))
{
    ev->sigev_notify          = SIGEV_THREAD;
    ev->sigev_notify_function = fn;
}

/* Any caller installing a SA_SIGINFO handler. The SDK's own macro is one underscore pair short of
   the union member it names, so this is a compile error without the overlay. */
static void on_signal(int sig, siginfo_t *info, void *uctx)
{
    (void)sig; (void)info; (void)uctx;
}

static int install(void)
{
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = on_signal;
    sa.sa_flags     = SA_SIGINFO;
    return sigaction(SIGSEGV, &sa, 0);
}

/* Mesa's radv_amdgpu_cs.c, which compares a return code against -ENODATA. */
static int is_no_data(int r)
{
    return r == -ENODATA;
}

/* sigaltstack. The overlay used to replace it with a layout-translating shim, because the SDK's
 * stack_t was Linux-ordered; the header is FreeBSD's own since ORB-18, so this is now only a check
 * that the tag is still usable as a type and the fields are still spelled this way. */
static int alt_stack(void *buf, size_t n)
{
    struct sigaltstack ss;
    ss.ss_sp    = buf;
    ss.ss_size  = n;
    ss.ss_flags = 0;
    return sigaltstack(&ss, (stack_t *)0);
}

int main(void)
{
    void *p = malloc(16);
    struct sigevent ev;
    arm_event(&ev, 0);
    int n = (int)usable(p) + is_no_data(-ENODATA) + (install() == 0 ? 0 : 0)
          + (alt_stack(p, 16) == 0 ? 0 : 0);
    free(p);
    return n > 0 ? 0 : 1;
}

/* hello-world for the orbis-sdk bundle, and the first half of the publication gate.
 *
 * It is not a greeting. Every line below touches one thing the bundle has to have got right,
 * and each says which. If this compiles and links, the bundle's LAYOUT is correct; if it does
 * not, nothing further is worth trying.
 *
 * ⚠ IT IS NOT RUN. Nothing here executes on this host or on a console during the gate - a
 * cross-linked PS4 image cannot run on the build machine. What the gate proves is that the
 * image was produced, and that every path on the link line came out of the bundle. The
 * orbis-compat README makes the same distinction about its own tests and is worth repeating:
 * "A file that cross-compiles is not evidence that it is correct."                          */

#include <orbis_prefix.h>   /* the -include prefix; here as a plain include so this file also
                               compiles for a reader who passes no -include at all         */
#include <stdio.h>
#include <malloc_np.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>    /* ENODATA, which is absent here as on FreeBSD; the overlay defines it */
#include <pthread.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <execinfo.h>       /* the SDK does not ship this. musl has no execinfo.h by design,
                               so this include alone proves orbis-compat/include is being
                               searched AHEAD of sdk/include rather than behind it        */

#include <orbis/libkernel.h>

/* ⚠ THE SDK's LOG CHANNEL, AND THE POINT OF TAKING IT HERE. orbis_log.h in the overlay's archive
 * is hooks with no sink; ps4_app.h is the sink, and CMakeLists.txt says why an example should
 * demonstrate it rather than printf. What this buys, concretely: every line below lands in
 * /data/orbis-hello.log, which tools/logs.sh fetches afterwards with `logs.sh hello`, and
 * which is still there an hour later. printf lands in klog, where it costs 8.3-14.9 ms of blocked
 * calling thread per line and is gone as soon as nobody is draining it.                       */
#include <ps4_app.h>

/* Compile-time assertions, so a wrong include ORDER is a compiler error rather than a
 * pthread_mutexattr_t overrun somebody finds on hardware six weeks later.
 *
 * The four attribute types and the mutex are opaque pointers in FreeBSD's <pthread.h>, which is the
 * sysroot's since ORB-18; musl declared them as inline structs of other sizes. So this is the cheap
 * test for "am I compiling against orbsdk's headers", and getting it wrong is a build failure rather
 * than silence. abi/orbis_abi.h holds the whole table, asserted against the kernel. */
_Static_assert(sizeof(pthread_mutexattr_t)   == sizeof(void *), "the sysroot's headers are not in use");
_Static_assert(sizeof(pthread_condattr_t)    == sizeof(void *), "the sysroot's headers are not in use");
_Static_assert(sizeof(pthread_barrierattr_t) == sizeof(void *), "the sysroot's headers are not in use");
_Static_assert(sizeof(pthread_spinlock_t)    == sizeof(void *), "the sysroot's headers are not in use");
_Static_assert(sizeof(pthread_mutex_t)       == sizeof(void *), "the sysroot's headers are not in use");

/* pthread_once_t is 16 bytes here, not musl's 4: FreeBSD's is { int state; pthread_mutex_t mutex; }
 * (ORB-18, ABI.md). Sony's pthread_once writes one byte into it, which fits either way. */
_Static_assert(sizeof(pthread_once_t) == 16, "pthread_once_t is not FreeBSD's");

/* Three names the SDK's own headers leave out, each of which was a patch in a consumer before
 * it was a line in the overlay. Naming them here is what makes their absence a build failure
 * of the BUNDLE rather than a surprise in somebody's port. */
#ifndef ENODATA
#  error "ENODATA is absent - the sysroot's errno.h is not in use"
#endif
#ifndef sigev_notify_function
#  error "sigev_notify_function is absent - the sysroot's signal.h is not in use"
#endif

static void *worker(void *arg)
{
    /* The thread-stack floor. scePthreadCreate gives every thread 64 KiB and a shader compile
     * does not fit in it; the overlay's policy is that a thread which did not choose gets what
     * the main thread has. Nothing is asserted about the NUMBER here - it is read at runtime
     * on the console, not compiled in - only that the interposer is linked and callable. */
    (void)arg;
    return NULL;
}

int main(void)
{
    void *frames[8];
    pthread_t t;
    size_t n;

    /* ⚠ FIRST STATEMENT OF main(), AND ps4_app.h SAYS SO FOR A REASON: this call opens (and
     * truncates) the log file and reads /app0/ps4-run.cfg, and both answers are what every later
     * line depends on. A title that logged before this ran would have written those lines to the
     * other channel and then changed its mind. The name given here is the file's name -
     * /data/orbis-hello.log - not a product name, because every title linking ps4-app shares this
     * code and none of them may hard-code another's path. */
    ps4_app_init("hello", PS4_APP_STAMP);

    /* sceKernelDebugOutText is the console's own channel and needs no library of ours. It stays,
     * once, as the FLOOR: it is what still speaks when the file could not be opened at all, and a
     * bundle whose very first line is missing is a different failure from one whose log is empty. */
    sceKernelDebugOutText(0, "orbis-sdk bundle: hello\n");
    ps4_log("hello: the log you are reading is the file; klog got the line above");

    /* backtrace(3): in liborbis-compat.a, declared by sysroot/headers/execinfo.h, which neither
     * FreeBSD's base libc nor musl ships. Calling it here proves it links and runs; it does NOT
     * prove it would be present in a program that never mentions it, because this call is itself
     * the reference that pulls the member in. Nothing currently checks that case - no archive is
     * taken whole any more (ORB-57), backtrace is not in the -u OVERRIDE list, and the gate has no
     * llvm-nm check on the linked image, although this comment claimed one until ORB-64. In
     * practice orbis_thread.o references orbis_unwind_collect and pulls orbis_backtrace.o in with
     * it, which is an accident of the call graph rather than a guarantee. */
    n = (size_t)backtrace(frames, 8);
    ps4_log("backtrace: %zu frames", n);

    /* malloc_usable_size through <malloc_np.h>, which is where FreeBSD declares it and jemalloc
     * defines it (ORB-58). musl declared it in <stdlib.h>, so a port that reached for it there
     * compiles no longer. */
    {
        void *p = malloc(64);
        ps4_log("malloc_usable_size(64) = %zu", p ? malloc_usable_size(p) : (size_t)0);
        free(p);
    }

    if (pthread_create(&t, NULL, worker, NULL) == 0)
        pthread_join(t, NULL);

    sceKernelDebugOutText(0, "orbis-sdk bundle: all checks passed\n");
    ps4_log("orbis-sdk bundle: all checks passed");

    /* ⚠ THIS DOES NOT RETURN, AND RETURNING IS THE BUG IT REPLACES. Every check above had already
     * passed the first time this ran on hardware, and the console still reported a crash:
     *
     *     # signal: 12 (SIGSYS)
     *     # rip: 00000008000028bc        <- libkernel.sprx
     *     # BrF: 000000000045a330        <- .plt slot 56 in this binary = _exit@plt
     *
     * main() returned 0, musl called exit(), exit() called libkernel's _exit, and the kernel
     * refused the syscall underneath it. optional/ps4_app.cpp names the same thing from the other
     * side: "returning from main() is reported as CE-34878-0 and reads exactly like a crash", which
     * is why ps4_app_init() installs ps4_idle_forever as the fatal action.
     *
     * ps4_app owns that policy and this example now links it, so the answer is ps4_idle_forever()
     * below rather than a loop written here. A worked example that ends in a crash report teaches
     * the wrong thing to whoever copies it first.
     *
     * ⚠ THIS EXAMPLE REFUSED ps4_app UNTIL 2026-09-20, ON AN ARGUMENT THAT HAS SINCE EXPIRED.
     * The argument was "-lSceNet": ps4_app needed the network stack for the UDP log sink, and a
     * consumer that only wanted a working mmap should not inherit it. The sink is deleted, the
     * network stack went with it, and what remains is a file on /data and a termination policy -
     * which is what a first example should be showing, not avoiding.
     *
     * Close it from the PS button menu. The line above is the success marker; a run that reaches it
     * has passed, whatever the console does with the process afterwards. Afterwards is the point:
     * `tools/logs.sh hello` fetches /data/orbis-hello.log and the run is still readable. */
    /* ⚠ ps4_idle_forever(), NOT A HAND-ROLLED for(;;) sleep(1). They are the same thing on a
     * console and NOT the same thing anywhere else: this one returns when the host left
     * `autoexit=1` in /app0/ps4-run.cfg, which is how a harness gets an exit code out of bytes
     * built once. The hand-rolled loop was the version that forced a second binary to exist. */
    ps4_idle_forever("hello");
    return 0;
}

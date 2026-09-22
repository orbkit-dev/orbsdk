// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* One thing every consumer of this SDK needs, moved out of a game that happened to write it first.
 *
 * ⚠ THE FILE LIVED IN orbis-compat/include/ UNTIL 2026-09-20. It is here now because this is a
 * name a program CALLS; the overlay is what a linker reaches without being told. See
 * orbis-compat/README.md §1.1 for the three roofs and the nm test that assigns a file to one.
 *
 * They arrived here from OpenGothic's ps4/og_ps4_boot.cpp, which is 960 lines of which most is about
 * Gothic - VDF archives, save paths, a data inventory. This one is not:
 *
 *   installCrashHandlers() a title that dies quietly is a bug report with no content, and the
 *                          overlay is what supplies backtrace(3) and the mmap map this walks - so
 *                          this handler is the first thing above that correction layer.
 *
 * ⚠ THIS REPORTS; IT DOES NOT DECIDE WHAT HAPPENS NEXT. After a fatal event it calls
 * orbis_fatal_action(), which the application registers - idling for a debugger and exiting are both
 * legitimate and only the application knows which it wants. On this console the choice is visible to
 * the user: a process that exits gets a system error dialog, one that idles keeps the screen.
 */
#ifndef _ORBIS_BOOT_H
#define _ORBIS_BOOT_H

namespace orbis {

/// Installs a std::terminate handler and SA_SIGINFO handlers for SIGSEGV/BUS/FPE/ILL/ABRT, on an
/// alternate stack so that a stack overflow can still report itself. Logs only if an install fails.
void installCrashHandlers();

}

#endif /* _ORBIS_BOOT_H */

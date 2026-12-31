/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 */
#ifndef _ORBIS_BOOT_H
#define _ORBIS_BOOT_H

namespace orbis {

/// Reports an uncaught exception, SIGSEGV, SIGBUS, SIGFPE, SIGILL and SIGABRT through orbis_log_fatal, then calls
/// orbis_fatal_action and ends the process. Call it on the main thread, once.
void installCrashHandlers();

}

#endif /* _ORBIS_BOOT_H */

// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The unwinder behind backtrace(3). Not installed.
#pragma once

#ifdef __cplusplus
extern "C"
#endif
// Return addresses, innermost first, without the `skip` innermost ones. Returns how many.
int orbis_unwind_collect(void** buffer, int size, int skip);

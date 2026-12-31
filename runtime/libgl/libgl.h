// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
#pragma once

// Mesa's function for a command. Ends the program with the command's name in the log if there is none.
void (*orbsdk_gl_require(const char *name))(void);

/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The module's last constructor leaves a number in the register of a result. The PlayStation 5 refused such a module
 * when _init passed it on (doc-19).
 */
static int leave_a_number(void) { return -1; }
__attribute__((section(".init_array"), used)) static int (*const last)(void) = leave_a_number;

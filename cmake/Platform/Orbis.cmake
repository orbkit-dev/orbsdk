# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# CMAKE_SYSTEM_NAME Orbis: the PlayStation 4 on orbsdk (ORB-13). Generic underneath - no shared
# libraries, neither UNIX nor WIN32 - plus the API for programs in orbsdk/package.cmake.
include(Platform/Generic)
include("${CMAKE_CURRENT_LIST_DIR}/../orbsdk/package.cmake")

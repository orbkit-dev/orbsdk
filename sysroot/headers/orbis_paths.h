/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * Where relative paths go. The consoles let no title change its working directory, so open(), stat(), mkdir() and the
 * other functions that take a path put a directory in front of a relative one: /data/<title id>/ until the program
 * calls chdir(), or chooses the first one here. doc-6.
 */
#ifndef ORBIS_PATHS_H
#define ORBIS_PATHS_H

#ifdef __cplusplus
#include <string>

namespace orbis {

/* The directory, with a slash at the end. The first call makes it. */
const std::string& anchorRoot();

}

extern "C" {
#endif

/* An absolute path. Call it before anything uses a relative path; later calls are ignored and logged, and chdir() is the way then. */
void orbis_set_anchor_root(const char *path);

#ifdef __cplusplus
}
#endif

#endif /* ORBIS_PATHS_H */

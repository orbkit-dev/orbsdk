/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * Where relative paths go. A title has no working directory, so open(), stat(), mkdir() and the other functions that
 * take a path put a directory in front of a relative one: /data/<title id>/, unless the program chooses. doc-6.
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

/* An absolute path. Call it before anything uses a relative path; later calls are ignored and logged. */
void orbis_set_anchor_root(const char *path);

#ifdef __cplusplus
}
#endif

#endif /* ORBIS_PATHS_H */

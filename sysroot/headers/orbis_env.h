/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A setting from the environment, else from /data/orbis-env.txt. A program and each module that it loads have their own
 * C library and so their own environment; the file is what they share.
 */
#ifndef ORBIS_ENV_H
#define ORBIS_ENV_H

#ifdef __cplusplus
extern "C" {
#endif

/* Null when neither has it. The file is read once: KEY=VALUE lines, and '#' starts a comment line. */
const char *orbis_env_get(const char *name);

#ifdef __cplusplus
}
#endif

#endif /* ORBIS_ENV_H */

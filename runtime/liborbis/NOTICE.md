# liborbis: provenance

The platform library a program calls by name. It is linked with `-lorbis`, outside `--whole-archive` (ORB-40).

| files | from | at |
|---|---|---|
| `src/orbis_jit.c`, `src/orbis_boot.cpp`, `src/orbis_ime.cpp`, `src/orbis_data.cpp`, `include/orbis_{runtime,jit,boot,ime,data,audio}.h` | orbis-porting-kit `runtime/` | 88508eb |
| `src/orbis_env.cpp`, `src/orbis_log.c`, `src/orbis_sysconf.cpp`, `src/orbis_timer.cpp` | orbis-compat `src/`, by way of `runtime/libc-fixes` (ORB-39) | ff3c795 |

Both repositories are the maintainer's own and MIT-licensed; see `LICENSE`. The headers of the four
orbis-compat members (`orbis_env.h`, `orbis_log.h`, `orbis_timer.h`) are in `sysroot/headers` with the
rest of the overlay's.

# liborbis: provenance

The platform library a program calls by name. It is linked with `-lorbis`; nothing in the sysroot is taken whole-archive any more (ORB-40, ORB-57).

| files | from | at |
|---|---|---|
| `src/orbis_jit.c`, `src/orbis_boot.cpp`, `src/orbis_ime.cpp`, `src/orbis_data.cpp`, `include/orbis_{runtime,jit,boot,ime,data,audio}.h` | orbis-porting-kit `runtime/` | 88508eb |
| `src/orbis_env.cpp`, `src/orbis_log.c`, `src/orbis_sysconf.cpp` | orbis-compat `src/`, by way of `runtime/libc-fixes` (ORB-39) | ff3c795 |
| `src/orbis_arc4random.c` | orbsdk, written for ORB-32 | — |
| `src/orbis_bigheap.c` | orbsdk, written for ORB-42.4 | — |

Both repositories are the maintainer's own and MIT-licensed; see `LICENSE`. The headers of the three
orbis-compat members are in `sysroot/headers`: `orbis_env.h` and `orbis_log.h`. `orbis_sysconf.cpp`
has no header of its own, and `sysroot/headers/orbis_timer.h` belongs to `runtime/libc-fixes`'
`orbis_sigev.cpp`, not to anything here.

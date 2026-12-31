# libc-fixes: provenance

Functions that replace the C library's own on this console. They are linked as `liborbsdk-overrides.a`, and the driver's
config file asks for each by name (decision-20, doc-11).

| files | from |
|---|---|
| `src/orbis_abort_report.c`, `src/orbis_backtrace.c`, `src/orbis_mmap.cpp`, `src/orbis_paths.cpp`, `src/orbis_sigev.cpp`, `src/orbis_thread.cpp`, `test/` | orbis-compat at ff3c795, and changed here since |
| `src/orbis_stdout.c` | written for orbsdk |

orbis-compat is by the same author, under the MIT licence (`LICENSE`). Each file has its own SPDX line.

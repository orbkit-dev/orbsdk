# libc: provenance

orbsdk's C library is FreeBSD's `lib/libc`, built from the pinned source (`freebsd.lock`) and not vendored here. This directory holds only the build (`meson.build`), the source list read off FreeBSD's Makefiles (`sources.txt`), and stand-in headers (`include/`). doc-20.

| files | from | licence |
|---|---|---|
| everything compiled into `libc.a` | FreeBSD stable/11 at the commit in `freebsd.lock` | BSD (each file's own header: BSD-2-Clause, BSD-3-Clause, ISC, and gdtoa's and tzcode's permissive terms) |
| `meson.build`, `meson_options.txt`, `include/` | orbsdk | BSD-2-Clause |

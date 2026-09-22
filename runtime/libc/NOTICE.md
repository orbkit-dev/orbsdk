# libc: provenance

orbsdk's C library is FreeBSD's `lib/libc`, built from the pinned source (`freebsd.lock`) and not vendored here (doc-20), over libkernel's exports (doc-21).

| files | from | licence |
|---|---|---|
| everything listed in `sources.txt` | FreeBSD stable/11 at the commit in `freebsd.lock` | BSD (each file's own header: BSD-2-Clause, BSD-3-Clause, ISC, and gdtoa's and tzcode's permissive terms) |
| `patches/` | orbsdk's changes to those files | the licence of the file patched |
| `meson.build`, `meson_options.txt`, `check-archive.sh`, `include/`, `src/`, `sys/` | orbsdk | BSD-2-Clause |

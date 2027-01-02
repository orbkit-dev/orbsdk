---
id: decision-21
title: 'The sysroot ships a few headers FreeBSD does not'
date: '2026-09-22 22:20'
status: accepted
---
## Context

decision-3 pins the sysroot's headers to FreeBSD 11, and ORB-18 made that real: every header a
program sees is FreeBSD's, patched only where the kernel measurably disagrees. The layer above it
(`sysroot/headers`) held orbsdk's own interfaces — `orbis_*.h`, `ps4_app.h` — and one header FreeBSD
does have but keeps in another library, `execinfo.h`.

Then the ports arrived. Of the 17 libretro cores that stopped building when musl left (ORB-58), five
failed on the *name* of a header rather than on anything it contains:

```
./nall/platform.hpp:47:12: fatal error: 'endian.h' file not found                 bsnes_mercury, mesen
.../sysroot/usr/include/malloc.h:3:2: error: "<malloc.h> has been replaced by <stdlib.h>"
                                                       emuscv, mupen64plus_next, parallel_n64
```

`<endian.h>` is glibc's and musl's name for what FreeBSD calls `<sys/endian.h>`; the contents are the
same byte-order macros. FreeBSD's `<malloc.h>` exists only to `#error`, which is good advice for code
being written and no help to a port that already includes it.

The alternative is a patch per core, in `ports/libretro-cores/patches/`, saying `#include <sys/endian.h>`
instead. Five patches today, and one more every time a port is added, for a difference that is not
about this platform at all.

## Decision

**`sysroot/headers` may carry a header FreeBSD does not ship, when it only gives an existing
declaration the name portable code uses.** Three exist:

| header | what it does | why |
|---|---|---|
| `execinfo.h` | declares `backtrace`, `backtrace_symbols`, `backtrace_symbols_fd` | FreeBSD keeps these in libexecinfo, which orbsdk does not build; the implementation is `runtime/libc-fixes/src/orbis_backtrace.c` over the unwinder already in the link |
| `endian.h` | `#include <sys/endian.h>` | the name glibc and musl use |
| `malloc.h` | `#include <stdlib.h>` and `<malloc_np.h>` | the name a port uses to reach the allocator and `malloc_usable_size` |

The bar for a fourth: it must **rename, not invent**. A header that declares something this platform
does not have, or that changes a type or a value, is not this — that is a patch to FreeBSD's own
header, with a measurement and a negative control (`sysroot/patches/freebsd`, `abi/check.sh`), or it
is a per-port patch.

## Consequences

- Five libretro cores, and every future port that includes `<endian.h>` or `<malloc.h>`, need no
  patch of their own.
- The sysroot is no longer exactly FreeBSD's header set, and `NOTICE.md` says so: the highest layer is
  orbsdk's, and these three are in it.
- The risk is a port that *tests* for `<malloc.h>` to decide it is on glibc. Nothing in this tree does
  (`__FreeBSD__` is what they test), and a port that did would already be wrong about this platform.
- What this does **not** cover, and what stays a per-port patch, from the same sweep: `SOL_TCP`
  (Linux's alias for `IPPROTO_TCP`), `CLOCK_MONOTONIC_RAW`, `<sys/io.h>` (x86 port I/O),
  `pthread_set_name_np` reached without `<pthread_np.h>`, and the cores that relied on musl's header
  chain to declare `round`, `fseeko` or `snprintf` for them. Each of those is a real difference in what
  the platform provides, not a spelling.
- **What would reverse this**: a program that takes the presence of `<malloc.h>` or `<endian.h>` for glibc and builds wrongly.

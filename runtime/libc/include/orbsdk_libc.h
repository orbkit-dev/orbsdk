/* orbsdk: force-included into every libc source (runtime/libc/meson.build). ORB-57, doc-20.
 *
 * __sym_compat emits foo@FBSD_1.0 for the old ABI a shared libc keeps beside the current one. A
 * static libc has no version map, so the linker refuses such a symbol; the old ABI is not wanted. */
#include <sys/cdefs.h>
#undef __sym_compat
#define __sym_compat(sym, impl, verid)

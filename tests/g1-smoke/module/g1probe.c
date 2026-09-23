/* The importing half of ORB-26's export probe: a .prx that binds to the eboot that loaded it.
 *
 * It is a second module and not part of g1mod on purpose. If the loader refuses to bind an
 * executable's export library, it refuses to load the whole .prx — and folding this into g1mod would
 * take the constructor, libc++, DT_INIT and unload checks down with it, losing the rest of the
 * console run to the one thing being tried for the first time.
 *
 * Nothing here calls libc on the way in: the two imports are read first and formatted afterwards, so
 * a crash in snprintf cannot be mistaken for an unbound symbol.
 *
 * SPDX-License-Identifier: MIT
 */
#include <stdio.h>

/* Resolved at link time against the stub `orbis-nids.py stubs` generates from the eboot's own export
 * list, and at load time — if the loader cooperates — against the eboot itself. */
extern int orbis_probe_host_add(int a, int b);
extern int orbis_probe_host_datum;

#define WANT_ADD   (0x5a5a00 + 40 + 2)
#define WANT_DATUM 0x0badf00d

/* Returns a bitmask: 1 the call bound and answered, 2 the object bound and read. 3 is the pass. */
__attribute__((visibility("default"))) int g1probe_host(char *out, int n)
{
	const int sum = orbis_probe_host_add(40, 2);
	const int datum = orbis_probe_host_datum;
	const int ok = (sum == WANT_ADD) | ((datum == WANT_DATUM) << 1);
	snprintf(out, (size_t)n, "add(40,2)=0x%x datum=0x%x", (unsigned)sum, (unsigned)datum);
	return ok;
}

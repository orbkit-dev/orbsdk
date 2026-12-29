/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The first orbsdk program for the PlayStation 5: gate G3 (ORB-101). It needs the crt and libkernel, and
 * no libc, so that a failure can only be the image or the package. Three signs of life, because it is not
 * known whether a title's text reaches klog (doc-29): the debug channel, stdout, and at the end a fault
 * whose register values nobody else would have.
 */
#include <prospero/libkernel.h>
#include <sys/mman.h>
#include <stdint.h>

/* What the crt takes from a libc. */
char **environ;
const char *__progname;
int atexit(void (*f)(void)) { (void)f; return 0; }
__attribute__((noreturn)) void exit(int status)
{
	/* The deliberate fault: ud2 with "ORBSDKG3" in %rax and main's status in %rbx. */
	__asm__ volatile("ud2" : : "a"(0x4F524253444B4733ull), "b"((uint64_t)(uint32_t)status));
	__builtin_unreachable();
}

static char line[256];
static unsigned at;
static void put(const char *s) { while (*s && at < sizeof line - 2) line[at++] = *s++; }
static void hex(uint64_t v)
{
	put("0x");
	for (int i = 60; i >= 0; i -= 4)
		if (v >> i || i == 0) { char c[2] = { "0123456789abcdef"[(v >> i) & 15], 0 }; put(c); }
}
static void bytes(const unsigned char *p, unsigned n)
{
	for (unsigned i = 0; i < n; i++) {
		char c[3] = { "0123456789abcdef"[p[i] >> 4], "0123456789abcdef"[p[i] & 15], 0 };
		put(c);
	}
}
/* Each line goes out on both channels, marked, so that klog says which one arrives. */
static void say(void)
{
	unsigned n = at;
	line[n] = '\n'; line[n + 1] = 0;
	line[8] = 'd'; sceKernelDebugOutText(0, line);
	line[8] = 'o'; sceKernelWrite(1, line, n + 1);
	at = 0;
}
#define SAY(...) do { put("[G3-hell?] "); __VA_ARGS__; say(); } while (0)

/* .init_array runs once or twice: the PS5's loader may walk it as well as the crt (doc-31, section 6). */
static volatile int constructed;
__attribute__((constructor)) static void ctor(void) { constructed++; }
static __thread volatile uint32_t tls_data = 0x600DDA7A, tls_zero;

int main(int argc, char **argv)
{
	SAY(put("hello from orbsdk on prospero"));
	SAY(put("argc "); hex((unsigned)argc); put(" argv0 "); put(argc > 0 && argv[0] ? argv[0] : "(none)"));
	SAY(put("constructors ran "); hex((unsigned)constructed); put(" time(s), want 0x1"));
	SAY(put("tls data "); hex(tls_data); put(" want 0x600dda7a, zero "); hex(tls_zero); put(", at "); hex((uintptr_t)&tls_data));
	SAY(put("rsp "); hex((uintptr_t)__builtin_frame_address(0)); put(" main "); hex((uintptr_t)main));
	SAY(put("direct memory "); hex(sceKernelGetDirectMemorySize()));

	/* For orbdata: what sceKernelVirtualQuery writes for a mapping whose facts are known. */
	void *p = 0;
	const size_t length = 0x24000;
	int32_t rc = sceKernelMapNamedFlexibleMemory(&p, length, PROT_READ | PROT_WRITE, 0, "orbsdk-g3");
	SAY(put("flexible map rc "); hex((uint32_t)rc); put(" at "); hex((uintptr_t)p); put(" length "); hex(length); put(" prot 0x3"));
	static unsigned char info[0x100];
	for (unsigned i = 0; i < sizeof info; i++) info[i] = 0xAA;
	if (rc == 0) {
		static const size_t sizes[] = { 0x48, 0x50, 0x60, 0x80, 0x100 };
		for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++) {
			rc = sceKernelVirtualQuery((char *)p + 0x4000, 0, info, sizes[i]);
			SAY(put("virtual query size "); hex(sizes[i]); put(" rc "); hex((uint32_t)rc));
			if (rc == 0) break;
		}
		for (unsigned o = 0; o < sizeof info; o += 0x40)
			SAY(put("info+"); hex(o); put(" "); bytes(info + o, 0x40));
	}
	for (unsigned i = 1; i <= 5; i++) {
		SAY(put("alive "); hex(i); put(" of 0x5"));
		sceKernelUsleep(1000000);
	}
	SAY(put("last line; now ud2 with rax 0x4f524253444b4733 and rbx 0x33"));
	return 0x33;
}

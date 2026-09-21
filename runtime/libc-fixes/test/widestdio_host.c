/* Host test of orbis_wchar32.c's wide stdio: a character outside the BMP, written and read back through
 * a real FILE, pushed back with ungetwc, and an invalid sequence reported as EILSEQ.
 *
 *   cc -DORBIS_WCHAR32_TEST test/widestdio_host.c src/orbis_wchar32.c && ./a.out
 *
 * SPDX-License-Identifier: MIT
 */
#include <errno.h>
#include <stdio.h>

typedef __WCHAR_TYPE__ w32_t;
typedef unsigned w32_wint_t;
w32_wint_t t_fputwc(w32_t, FILE *);
w32_wint_t t_fgetwc(FILE *);
w32_wint_t t_ungetwc(w32_wint_t, FILE *);

static int fails;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FAIL  " __VA_ARGS__); printf("\n"); } } while (0)

int main(void)
{
	FILE *f = tmpfile();
	const w32_t text[] = { 'a', 0xE9, 0x20AC, 0x1F600, 0 };
	for (const w32_t *p = text; *p; p++) CHECK(t_fputwc(*p, f) == (w32_wint_t)*p, "fputwc U+%X", (unsigned)*p);
	CHECK(ftell(f) == 1 + 2 + 3 + 4, "10 UTF-8 bytes, got %ld", ftell(f));
	rewind(f);
	for (const w32_t *p = text; *p; p++) {
		w32_wint_t c = t_fgetwc(f);
		CHECK(c == (w32_wint_t)*p, "fgetwc U+%X, got U+%X", (unsigned)*p, c);
		if (*p == 0x20AC) {
			CHECK(t_ungetwc(c, f) == c, "ungetwc U+20AC");
			CHECK(t_fgetwc(f) == c, "fgetwc after ungetwc U+20AC");
		}
	}
	CHECK(t_fgetwc(f) == 0xffffffffU, "WEOF at the end");
	fclose(f);

	f = tmpfile();
	fputs("\xe2\x82", f);                     /* a truncated 3-byte sequence */
	rewind(f);
	errno = 0;
	CHECK(t_fgetwc(f) == 0xffffffffU && errno == EILSEQ, "a truncated sequence is WEOF with EILSEQ (errno %d)", errno);
	fclose(f);

	printf("%s widestdio_host (%d failed)\n", fails ? "FAILED" : "ok      ", fails);
	return fails != 0;
}

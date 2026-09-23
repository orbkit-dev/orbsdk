---
id: decision-27
title: "UTF-8 is this libc's only encoding, from the first instruction"
date: '2026-09-23 15:10'
status: accepted
---
## Context

FreeBSD's `C` locale is single-byte. `_none_wcrtomb` refuses any `wchar_t` above `UCHAR_MAX` with
EILSEQ and `MB_CUR_MAX` is 1, so nothing outside Latin-1 can be encoded at all. musl's `C` locale was
UTF-8 always, so every port in this tree was written against a libc where wide I/O handled the whole of
Unicode without being asked. Measured on the console with `tests/g1-smoke`:

    wide  fputwc 2/4, 2 bytes; fgetwc U+61 U+E9 U+FFFFFFFF U+FFFFFFFF   <- want 4/4, 10, U+61 U+E9 U+20AC U+1F600

**The usual answer does not exist here.** `setlocale(LC_ALL, "C.UTF-8")` reads
`/usr/share/locale/C.UTF-8/LC_CTYPE` from disk and this console has no such directory. It is worse than
a missing file: `LC_COLLATE` is category 1 and `setlocale` walks categories in order, so the call dies in
`collate.c` before `setrunelocale.c` is reached. And `setlocale(LC_ALL, "C")` and `setlocale(LC_ALL, "")`
are no-ops — `current_categories[]` is statically `"C"` and `loadlocale` returns early when the name has
not changed. **The startup encoding is decided entirely by two static initialisers in
`lib/libc/locale/none.c`, and nothing a program does at run time can change it.**

Two facts made the choice cheap. `_UTF8_init` and both `__xlocale_*_ctype` are ordinary globals in the
built `libc.a`, and the `_UTF8_*` converters are **table-free**: the only use of the rune locale in
`utf8.c` is `l->runes = rl`, and neither `_UTF8_wcrtomb` nor `_UTF8_mbrtowc` reads `runes`,
`__invalid_rune`, `__sgetrune` or `__sputrune`. So the converters can be installed with
`_DefaultRuneLocale` untouched.

Measured exposure in the ports, which is why this is a libc decision and not a per-port one: **no fork
calls `setlocale(LC_CTYPE, …)` or `setlocale(LC_ALL, …)` in code that ships on PS4.** RetroArch's six
calls are `LC_NUMERIC`/`LC_TIME`; OpenGothic and sonic3air have none of their own. Both forks with real
wide-string code convert by hand and locale-free (sonic3air's `WString::toUTF8`, Tempest's `TextCodec`),
and RetroArch has **already** replaced `mbstowcs`/`wcstombs` in `encoding_utf.c:846-854` naming the C
locale as the reason. What is left going through the libc is libc++'s wide streams — the `fputwc` family
— and `swprintf`/`vswprintf`.

## Decision

**The `C` locale is UTF-8, installed by the static initialiser, before any code runs.** Two patches,
because `runtime/libc/meson.build` allows one target file per patch:

- `0005-utf8-converters-not-static.patch` drops `static` from the five `_UTF8_*` converters in
  `lib/libc/locale/utf8.c`. Their names are in the implementation's reserved namespace, so making them
  global collides with nothing.
- `0006-utf8-is-the-c-locale.patch` points both `__xlocale_global_ctype` and `__xlocale_C_ctype` at them,
  with `__mb_cur_max` 4 and `__mb_sb_limit` 128, and sets the two standalone ints of the same names that
  `<_ctype.h>`'s `__sbmaskrune` / `__sbtoupper` / `__sbtolower` inlines read.

`__xlocale_C_ctype` changes **deliberately**: it is what `*_l` functions get for `LC_C_LOCALE`, and
leaving it single-byte would mean two answers a program cannot choose between, since there is no
filesystem locale to switch to. A `C` locale that differs from the global one would be unreachable state
that shows up only as an inconsistency.

The alternatives, and why not:

- **A built-in named `C.UTF-8`.** Would need the whole of an `LC_CTYPE` file as C data — a `_RuneLocale`
  with its three `_RuneRange`s and `_RuneEntry` arrays — plus `"C.UTF-8"` added to the `"C"`/`"POSIX"`
  short-circuits in `collate.c:123` and `ldpart.c:64`, or only `setlocale(LC_CTYPE, …)` would work. It
  buys a name nothing calls: no port in this tree calls `setlocale` for LC_CTYPE at all.
- **Ship the locale files in each package.** Per-title data, at a path the kernel allows, and it still
  fails at LC_COLLATE first.
- **Leave it, and let each port set a locale it brings itself.** There is no locale to set. This reduces
  to "ports keep hand-rolling their own conversion", which is what they already do — and it leaves
  libc++'s wide streams broken with no port able to fix them.

## Consequences

**Encoding and decoding are correct; classification above U+00FF is not.** `_DefaultRuneLocale`'s
`__runetype` has 128 initialisers and no ext ranges, so `___runetype_l` answers 0 for every rune ≥ 256:
`iswalpha(U+20AC)` is 0 and `wcwidth(U+1F600)` is -1. That is the honest half of the fix and it is the
half every measured failure needs. Closing the other half means carrying an `LC_CTYPE` table as C data,
and no port has been shown to need it.

**This departs from FreeBSD's `C` locale on purpose**, so anything reasoning from "FreeBSD's C locale is
single-byte" is wrong here. The patch headers say so; `tests/libc/check.sh` section 8 asserts it out of
the built object — ten `_UTF8_*` relocations, `.data` starting `04000000 80000000` — with a negative
control that compiles the unpatched `none.c` and requires zero.

**`__mb_sb_limit` 128 changes `isalpha` and friends for bytes 0x80–0xFF**, which now have no single-byte
class. Correct for UTF-8, and a visible change for code that fed raw Latin-1 bytes to `<ctype.h>`.

**What would reverse this:** a port that genuinely needs a single-byte `C` locale — then the answer is
the named-locale machinery, giving it something to select, rather than changing the default back. Or
upstream FreeBSD gaining a built-in `C.UTF-8`, which would make this two patches to drop.

Written for ORB-61. Measurements in the task; the sysroot's side in doc-10, the patch registry in doc-14.

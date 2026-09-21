#!/bin/sh
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Fail if a link extracted one of libc.a's 16-bit wchar_t members. runtime/libc-fixes/src/orbis_wchar32.c
# replaces them, and the libc16 objects are renamed copies of the rest (scripts/build-runtimes.sh).
# --allow-multiple-definition would let either case through silently.
#
#   tools/check-wchar-link.sh <the linker's --why-extract output>
set -eu
why="$1"
[ -s "$why" ] || { echo "!! check-wchar-link: no linker --why-extract output at $why" >&2; exit 1; }

members='btowc c16rtomb c32rtomb mblen mbrlen mbrtoc16 mbrtoc32 mbrtowc mbsinit mbsnrtowcs mbsrtowcs
mbstowcs mbtowc wcrtomb wcsnrtombs wcsrtombs wcstombs wctob wctomb __ctype_get_mb_cur_max
wcpcpy wcpncpy wcscasecmp wcscasecmp_l wcscat wcschr wcscmp wcscpy wcscspn wcsdup wcslen wcsncasecmp
wcsncasecmp_l wcsncat wcsncmp wcsncpy wcsnlen wcspbrk wcsrchr wcsspn wcsstr wcstok wcswcs wmemchr
wmemcmp wmemcpy wmemmove wmemset wcscoll wcsxfrm iswspace wcswidth wcwidth wcstod wcstol wcsftime
swprintf vswprintf fnmatch getopt iconv regcomp regexec vfscanf
fgetwc fgetws fputwc fputws ungetwc fwide vfwprintf vfwscanf vswscanf swscanf fwprintf fwscanf
wprintf wscanf vwprintf vwscanf getwc getwchar putwc putwchar open_wmemstream'

bad=""
for m in $members; do
	if grep -F "libc.a(${m}.lo)" "$why" | awk -F'\t' -v m="libc.a(${m}.lo)" 'index($2, m) { found=1 } END { exit !found }'; then
		bad="$bad $m.lo"
	fi
done
if [ -n "$bad" ]; then
	echo "!! 16-bit wchar_t libc.a members were linked:$bad" >&2
	echo "!! define the symbol in runtime/libc-fixes/src/orbis_wchar32.c, or add a renamed copy to the" >&2
	echo "!! libc16 set in scripts/build-runtimes.sh." >&2
	grep -F -e "$(echo "$bad" | sed 's/ \([^ ]*\)/libc.a(\1)\n/g' | sed '/^$/d')" "$why" >&2 || true
	exit 1
fi
echo "check-wchar-link: no 16-bit wchar_t libc.a member extracted"

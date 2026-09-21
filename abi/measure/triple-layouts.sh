#!/usr/bin/env bash
# M1 (ORB-6): do the sce struct layouts agree under x86_64-scei-ps4 and a FreeBSD triple?
#
# The triple is the first irreversible decision (ORB-17). The two candidates differ in wchar_t width,
# __FreeBSD__ version, the bit-field alignment rule and NewAlign — and only the last two can move a
# struct. This compiles every sce header under both triples, dumps clang's own record layouts, and
# diffs them. Nothing is inspected by eye.
#
# Exit codes are the interface:  0 layouts agree  ·  1 they differ  ·  2 usage  ·  4 incomplete
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
CACHE="${ORBIS_CACHE:-${HOME}/.orbis}"
SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

A="${1:-x86_64-scei-ps4}"
B="${2:-x86_64-unknown-freebsd11}"

VERSION="$(awk -F': *' '/^version:/{print $2; exit}' "${ROOT}/llvm.lock")"
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              HOST=macos-arm64 ;;
  Linux/x86_64)              HOST=linux-x64   ;;
  Linux/aarch64|Linux/arm64) HOST=linux-arm64 ;;
  *) incomplete "unsupported host" ;;
esac
CC="${CACHE}/llvm/${VERSION}/${HOST}/bin/clang"
[[ -x ${CC} ]] || incomplete "no pinned clang at ${CC}; run scripts/fetch-llvm.sh"
[[ -d ${SDK}/include/orbis ]] || incomplete "no sce headers at ${SDK}/include/orbis"

WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

# One translation unit including every sce header. The sce headers are not self-contained — most
# use uint64_t without including <stdint.h> — so the preamble supplies what they assume rather than
# dropping them. A header excluded from the comparison is a struct not compared, so exclusions are
# counted and printed.
cat > "${WORK}/pre.h" <<'PRE'
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <wchar.h>
PRE

cp "${WORK}/pre.h" "${WORK}/all.c"
skipped=0
for h in "${SDK}"/include/orbis/*.h; do
  n="$(basename "${h}")"
  printf '#include <orbis/%s>\n' "${n}" > "${WORK}/one.c"
  if "${CC}" --target="${A}" -isystem "${SDK}/include" -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 \
       -fsyntax-only -include "${WORK}/pre.h" "${WORK}/one.c" 2>/dev/null; then
    printf '#include <orbis/%s>\n' "${n}" >> "${WORK}/all.c"
  else
    printf 'skip    orbis/%s does not compile even with the preamble\n' "${n}"
    skipped=$((skipped + 1))
  fi
done
printf 'headers %d compared, %d skipped\n' "$(( $(wc -l < "${WORK}/all.c") - $(wc -l < "${WORK}/pre.h") ))" "${skipped}"

# Only sce records are the question. The C library's own headers differ between the two triples for
# an unrelated and expected reason — musl gates parts of bits/alltypes.h on the __FreeBSD__ version —
# and the sysroot replaces those headers anyway (decision-3). Including them would answer a different
# question and answer it wrongly, so each record block is kept only if it is one of Sony's.
dump() { # dump <triple> <out>
  "${CC}" --target="$1" -isystem "${SDK}/include" -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 \
    -fsyntax-only -Xclang -fdump-record-layouts-complete "${WORK}/all.c" 2>/dev/null \
    | awk '
        /^ *0 \| (struct|union|class) / {
          keep = ($0 ~ /(struct|union|class) (Orbis|Sce|_Sce)/) || ($0 ~ /include\/orbis\//)
        }
        keep && !/^\*\*\*|Dumping AST/ && NF { print }
      ' > "$2" || true
  [[ -s $2 ]] || die "no sce record layouts produced for $1"
}

dump "${A}" "${WORK}/a.txt"
dump "${B}" "${WORK}/b.txt"

printf 'records %s\n' "$(grep -c 'sizeof=' "${WORK}/a.txt")"

if diff -u "${WORK}/a.txt" "${WORK}/b.txt" > "${WORK}/diff.txt"; then
  printf 'ok      %s and %s agree on every sce record layout\n' "${A}" "${B}"
  exit 0
fi

printf 'DIFFER  %s vs %s\n\n' "${A}" "${B}"
cat "${WORK}/diff.txt"
exit 1

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# How the reference param.sfo files beside this script were made: by RUNNING PkgTool.Core, the
# predecessor SDK's packaging tool, on inputs this script lists. Its output is read; its source and its
# binaries' strings are not. doc-28, ORB-79.3.1.
#
# ⚠ IT WILL STOP WORKING, AND THAT IS INTENDED. ORB-79.3.2 removes PkgTool.Core from orbsdk, after which
# this script has nothing to run. The fixtures are frozen: they are the measurement, and the test
# compares against them without needing the tool. Kept so the provenance of every fixture is a command
# anyone could rerun while the tool existed, not a claim.
#
#   tests/orbis-elf/sfo/generate-reference.sh <out-dir>
set -uo pipefail
# shellcheck source=../../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/scripts/env.sh"
case "$(uname -s)" in Darwin) PT="${ORBSDK_SDK}/bin/macos/PkgTool.Core" ;; *) PT="${ORBSDK_SDK}/bin/linux/PkgTool.Core" ;; esac
[[ -x ${PT} ]] || { echo "no PkgTool.Core at ${PT}; the fixtures are frozen and need no regeneration" >&2; exit 4; }
export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1
OUT="${1:?usage: generate-reference.sh <out-dir>}"; rm -rf "$OUT"; mkdir -p "$OUT"
# case <name> then lines "KEY TYPE MAXSIZE VALUE" on stdin (VALUE may contain spaces; may be empty)
mkcase() {
  local name="$1" d="$OUT/$1" rc=0
  mkdir -p "$d"; : > "$d/entries.txt"
  "$PT" sfo_new "$d/param.sfo" > "$d/log.txt" 2>&1 || rc=$?
  while IFS=$'\t' read -r k t m v; do
    [[ -z $k ]] && continue
    printf '%s\t%s\t%s\t%s\n' "$k" "$t" "$m" "$v" >> "$d/entries.txt"
    "$PT" sfo_setentry "$d/param.sfo" "$k" --type "$t" --maxsize "$m" --value "$v" >> "$d/log.txt" 2>&1 || { rc=$?; echo "rc=$rc on $k" >> "$d/log.txt"; }
  done
  echo "$rc" > "$d/exit.txt"
}
T=$'\t'
STD() { # the ten entries make-pkg.sh sets, in its order
cat <<X
APP_TYPE${T}Integer${T}4${T}1
APP_VER${T}Utf8${T}8${T}$2
ATTRIBUTE${T}Integer${T}4${T}0
CATEGORY${T}Utf8${T}4${T}gd
CONTENT_ID${T}Utf8${T}48${T}IV0000-$1_00-0000000000000000
DOWNLOAD_DATA_SIZE${T}Integer${T}4${T}0
SYSTEM_VER${T}Integer${T}4${T}0
TITLE${T}Utf8${T}128${T}$3
TITLE_ID${T}Utf8${T}12${T}$1
VERSION${T}Utf8${T}8${T}$2
X
}
STD ORBS00007 01.00 "orbsdk G1 smoke"             | mkcase c01-g1smoke
STD ORBS00007 01.00 "orbsdk G1 smoke"             | mkcase c01b-g1smoke-again
STD TMPS10023 01.00 "OpenGothic"                  | mkcase c02-short-title
STD ORBS00012 02.34 "RetroArch for PlayStation 4 built on orbsdk with Mesa zink and RADV, a title long enough to see the padding" | mkcase c03-long-title
STD ORBS00013 01.00 "Zażółć gęślą jaźń — ünïcödé ✓"  | mkcase c04-utf8-title
STD ORBS00007 01.00 "orbsdk G1 smoke" | tail -r  | mkcase c05-reverse-order
printf '' | mkcase c06-empty
printf "APP_TYPE${T}Integer${T}4${T}1\n" | mkcase c07-one-int
printf "TITLE${T}Utf8${T}128${T}hello\n" | mkcase c08-one-utf8
printf "TITLE_ID${T}Utf8${T}12${T}ABCDEFGHIJK\n" | mkcase c09-len-maxsize-minus-1
printf "TITLE_ID${T}Utf8${T}12${T}ABCDEFGHIJKL\n" | mkcase c10-len-equals-maxsize
printf "TITLE_ID${T}Utf8${T}12${T}ABCDEFGHIJKLMNOP\n" | mkcase c11-len-over-maxsize
printf "ATTRIBUTE${T}Integer${T}4${T}305419896\nSYSTEM_VER${T}Integer${T}4${T}4294967295\nAPP_TYPE${T}Integer${T}4${T}0\n" | mkcase c12-int-values
printf "TITLE${T}Utf8${T}128${T}first\nTITLE${T}Utf8${T}128${T}second value\n" | mkcase c13-set-twice
printf "TITLE${T}Utf8${T}128${T}\n" | mkcase c14-empty-string
printf "TITLE${T}Utf8${T}5${T}hi\n" | mkcase c15-odd-maxsize
printf "ZZZ${T}Utf8${T}8${T}z\nAAA${T}Utf8${T}8${T}a\nMMM${T}Integer${T}4${T}7\n" | mkcase c16-sort-check
# Ordinal or culture sort? These five keys order differently under the two.
printf "A_B${T}Integer${T}4${T}1\nAB${T}Integer${T}4${T}1\nAb${T}Integer${T}4${T}1\naB${T}Integer${T}4${T}1\nB${T}Integer${T}4${T}1\n" | mkcase c17-sort-ordinal
# The integer parser, at its edges.
printf "K${T}Integer${T}4${T}2147483647\n" | mkcase c18-int-max
printf "K${T}Integer${T}4${T}2147483648\n" | mkcase c19-int-over
printf "K${T}Integer${T}4${T}-1\n" | mkcase c20-int-minus-one
printf "K${T}Integer${T}4${T}0x10\n" | mkcase c21-int-hex
printf "K${T}Integer${T}4${T}abc\n" | mkcase c22-int-garbage
# Is a data entry aligned after one whose maxsize is not a multiple of 4? c15 has only one entry.
printf "AAA${T}Utf8${T}5${T}hi\nBBB${T}Integer${T}4${T}7\nCCC${T}Utf8${T}3${T}x\nDDD${T}Integer${T}4${T}9\n" | mkcase c23-odd-then-int

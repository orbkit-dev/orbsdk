#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# orbis-elf sfo against the frozen PkgTool.Core fixtures in ref/: byte-identical where expect.txt says
# `identical`, a nonzero exit and no file where it says `refuse`. Needs neither PkgTool.Core nor a
# build. doc-28, ORB-79.3.1.
#
# Exit codes are the interface:  0 ok  ·  1 failed
set -euo pipefail
# shellcheck source=../../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }

ELFTOOL="${ORBSDK_ROOT}/tools/orbis-elf.py"
REF="${ORBSDK_ROOT}/tests/orbis-elf/sfo/ref"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

# --- 1. every fixture: entries.txt goes in as argv, byte for byte ---------------------------------
python3 - "${ELFTOOL}" "${REF}" "${W}" <<'PY' || die "a fixture does not match what doc-28 says it should"
import os, subprocess, sys
tool, ref, w = sys.argv[1:4]
bad, n = [], {"identical": 0, "refuse": 0}
for case in sorted(os.listdir(ref)):
    d = os.path.join(ref, case)
    expect = open(os.path.join(d, "expect.txt"), "rb").read().split(b"\n")[0].decode()
    words = []
    for line in open(os.path.join(d, "entries.txt"), "rb").read().split(b"\n"):
        if line:
            f = line.split(b"\t", 3)
            assert len(f) == 4, f"{case}: {line!r}"
            words += [os.fsdecode(x) for x in f]
    out = os.path.join(w, case + ".sfo")
    r = subprocess.run([sys.executable, tool, "sfo", "--out", out, "--"] + words,
                       capture_output=True)
    if expect == "identical":
        n[expect] += 1
        if r.returncode != 0:
            bad.append(f"{case}: exit {r.returncode}: {r.stderr.decode().strip()}")
        elif open(out, "rb").read() != open(os.path.join(d, "param.sfo"), "rb").read():
            bad.append(f"{case}: bytes differ from PkgTool.Core's")
    elif expect == "refuse":
        n[expect] += 1
        if r.returncode == 0:
            bad.append(f"{case}: exited 0, should refuse")
        elif os.path.exists(out) or any(".tmp" in c for c in os.listdir(w)):
            bad.append(f"{case}: refused but left a file behind")
        elif b"FAILED" not in r.stderr:
            bad.append(f"{case}: refused without a message")
        else:
            print(f"         {case}: {r.stderr.decode().strip()}")
    else:
        bad.append(f"{case}: unknown expect {expect!r}")
for b in bad:
    print("  " + b)
if n["identical"] != 19 or n["refuse"] != 5:
    bad.append(f"expected 19 identical and 5 refuse fixtures, found {n}")
    print("  " + bad[-1])
if bad:
    sys.exit(1)
print(f"ok       {n['identical']} identical fixtures match byte for byte, {n['refuse']} refuse fixtures refused")
PY

# --- 2. the control: a one-byte change to a fixture is seen ---------------------------------------
cp "${REF}/c01-g1smoke/param.sfo" "${W}/mutated.sfo"
printf 'x' | dd of="${W}/mutated.sfo" bs=1 seek=300 conv=notrunc 2>/dev/null
python3 "${ELFTOOL}" sfo --out "${W}/control.sfo" -- \
  APP_TYPE Integer 4 1  APP_VER Utf8 8 01.00  ATTRIBUTE Integer 4 0  CATEGORY Utf8 4 gd \
  CONTENT_ID Utf8 48 IV0000-ORBS00007_00-0000000000000000  DOWNLOAD_DATA_SIZE Integer 4 0 \
  SYSTEM_VER Integer 4 0  TITLE Utf8 128 "orbsdk G1 smoke"  TITLE_ID Utf8 12 ORBS00007 \
  VERSION Utf8 8 01.00 >/dev/null
cmp -s "${W}/control.sfo" "${REF}/c01-g1smoke/param.sfo" || die "c01 from a shell call site differs"
! cmp -s "${W}/control.sfo" "${W}/mutated.sfo" || die "the comparison cannot see a changed byte"
printf 'ok       the comparison sees a one-byte change (control)\n'

# --- 3. a title through a shell: multi-byte, leading dashes, an option's spelling ------------------
for t in "Zażółć gęślą jaźń — ünïcödé ✓" "-=Game=-" "--help" "a  b	c" "'\"\$x\`"; do
  rm -f "${W}/t.sfo"
  python3 "${ELFTOOL}" sfo --out "${W}/t.sfo" -- TITLE Utf8 128 "$t" >/dev/null \
    || die "title '$t' refused"
  got="$(python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); sys.stdout.buffer.write(d[0x2c:].rstrip(b"\0"))' "${W}/t.sfo")"
  [[ "$got" == "$t" ]] || die "title '$t' came back as '$got'"
done
printf 'ok       a title with UTF-8, spaces, tabs, quotes and leading dashes passes a shell unmangled\n'

# --- 4. refusals doc-28 did not measure, decided in its section 7 --------------------------------
refuse() {  # $1: what; the rest: the entry words
  local what="$1"; shift
  rm -f "${W}/r.sfo"
  if python3 "${ELFTOOL}" sfo --out "${W}/r.sfo" -- "$@" >/dev/null 2>"${W}/r.err"; then
    die "accepted $what"
  fi
  [[ ! -e ${W}/r.sfo ]] || die "left a file after refusing $what"
  grep -q FAILED "${W}/r.err" || die "refused $what without a message"
}
refuse "an unknown type"            K Binary 4 1
refuse "an Integer of maxsize 8"    K Integer 8 1
refuse "a maxsize of 0"             K Utf8 0 ""
refuse "a word count not /4"        K Utf8 8
refuse "hex above 0x7fffffff"       K Integer 4 0xffffffff
refuse "-2147483649"                K Integer 4 -2147483649
refuse "a key with a space"         "A B" Integer 4 1
refuse "a value that is not UTF-8"  K Utf8 8 "$(printf 'a\377b')"
refuse "a 128-byte title in 128"    TITLE Utf8 128 "$(printf '%0128d' 0)"
refuse "an empty key"               "" Integer 4 1
refuse "a leading +"                K Integer 4 +5
refuse "a signed hex"               K Integer 4 -0x10
refuse "a space in a number"        K Integer 4 " 5"
refuse "a hex maxsize"              K Utf8 0x10 a
accept() {  # $1: the expected file; the rest: the entry words
  local want="$1"; shift
  python3 "${ELFTOOL}" sfo --out "${W}/a.sfo" -- "$@" >/dev/null || die "refused $*"
  cmp -s "${W}/a.sfo" "${want}" || die "$* does not give ${want##*/ref/}"
}
accept "${REF}/c20-int-minus-one/param.sfo" K Integer 4 -2147483648 K Integer 4 -1
accept "${REF}/c21-int-hex/param.sfo" K Integer 4 0X10
# A key set twice with a different type and maxsize: the last group wins entirely.
accept "${REF}/c08-one-utf8/param.sfo" TITLE Integer 4 7 TITLE Utf8 128 hello
python3 "${ELFTOOL}" sfo --out "${W}/r.sfo" -- K Integer 4 -2147483648 >/dev/null \
  || die "INT32_MIN refused"
# A refusal leaves an existing file as it was.
cp "${REF}/c07-one-int/param.sfo" "${W}/keep.sfo"
python3 "${ELFTOOL}" sfo --out "${W}/keep.sfo" -- K Integer 4 abc >/dev/null 2>&1 && die "accepted abc"
cmp -s "${W}/keep.sfo" "${REF}/c07-one-int/param.sfo" || die "a refusal changed the existing file"
printf 'ok       fourteen further refusals, INT32_MIN and three edge cases accepted, and a refusal leaves an existing file alone\n'

#!/usr/bin/env bash
# orbis-callsites on the host: a module whose call count is known because this file chose it, and
# the console's own images where the count can only be cross-checked. ORB-85.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
#
# The control module is built here with the pinned clang, so every number in section 2 is one this
# file wrote into the C: five calls, one tail call, two indirect calls, one import that is named in
# data and never called, one import that is read and never called. A count that comes out right for
# the wrong reason is the failure mode this project cares about, so each positive claim is paired:
# the same tool must report 2 where the source says 2 (section 3), must refuse a retail title
# (section 6), and must report zero for an import nothing calls (section 2).
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

TOOL="${ORBSDK_ROOT}/tools/orbis-callsites.py"
[[ -f ${TOOL} ]] || incomplete "no ${TOOL}"
[[ -x ${ORBSDK_LLVM_BIN}/clang ]] || incomplete "no ${ORBSDK_LLVM_BIN}/clang; run scripts/fetch-llvm.sh"
[[ -x ${ORBSDK_LLVM_BIN}/llvm-objdump ]] || incomplete "no ${ORBSDK_LLVM_BIN}/llvm-objdump"

W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
CS() { python3 "${TOOL}" --objdump "${ORBSDK_LLVM_BIN}/llvm-objdump" "$@"; }
# --target and -fuse-ld: the sysroot is not needed for this, only a cross link that produces an
# x86-64 ELF with a PLT. -nostdlib keeps it to the four functions below.
CC=("${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -nostdlib -fPIC)
LD=(-fuse-ld=lld)   # only on a link line: clang warns it is unused when it compiles

# --- 1. the control module ------------------------------------------------------------------------
# hot() is called five times through the PLT (-O0, so the compiler emits one call per call), once as
# a tail call (-O2 on a function whose body is one call), and twice through the GOT (-fno-plt, which
# makes the call read the pointer instead of jumping to a PLT entry). cold() is imported, its address
# is stored in a data word, and nothing calls it. hotdata is read once.
cat > "${W}/dep.c" <<'EOF'
int hot(int a) { return a + 1; }
int cold(int a) { return a - 1; }
int hotdata;
EOF
cat > "${W}/five.c" <<'EOF'
int hot(int);
int a1(int x) { return hot(x) + hot(x + 1) + hot(x + 2) + hot(x + 3) + hot(x + 4); }
EOF
cat > "${W}/tail.c" <<'EOF'
int hot(int);
int a3(int x) { return hot(x); }
EOF
cat > "${W}/noplt.c" <<'EOF'
int hot(int);
int cold(int);
extern int hotdata;
int (*const coldp)(int) = cold;
int b1(int x) { return hot(x) + hot(x * 2); }
int b2(void) { return hotdata; }
EOF
cat > "${W}/two.c" <<'EOF'
int hot(int);
int c1(int x) { return hot(x) + hot(x + 1); }
EOF
"${CC[@]}" "${LD[@]}" -O1 -shared -o "${W}/libdep.so" "${W}/dep.c" 2>/dev/null || die "the control dependency does not link"
"${CC[@]}" -O0 -c -o "${W}/five.o" "${W}/five.c"
"${CC[@]}" -O2 -c -o "${W}/tail.o" "${W}/tail.c"
"${CC[@]}" -O0 -fno-plt -c -o "${W}/noplt.o" "${W}/noplt.c"
"${CC[@]}" -O0 -c -o "${W}/two.o" "${W}/two.c"
"${CC[@]}" "${LD[@]}" -shared -o "${W}/ctl.so" "${W}/five.o" "${W}/tail.o" "${W}/noplt.o" "${W}/libdep.so" \
  || die "the control module does not link"
"${CC[@]}" "${LD[@]}" -shared -o "${W}/two.so" "${W}/two.o" "${W}/libdep.so" || die "the second control does not link"
printf 'ok      the control module links: five PLT calls, one tail call, two GOT calls by construction\n'

# --- 2. what the source says, read back out of the image ------------------------------------------
CS "${W}/ctl.so" --symbol hot --symbol cold --symbol hotdata > "${W}/ctl.txt" 2> "${W}/ctl.err" \
  || die "orbis-callsites failed on the control module: $(cat "${W}/ctl.err")"
counts() { sed -n "/^$1\$/,/site(s)/p" "${W}/ctl.txt" | sed -n 's/.*site(s)//p'; }
got="$(counts hot)"
[[ ${got} == ": call 5, indirect 2, tail 1" ]] \
  || die "hot: expected 'call 5, indirect 2, tail 1', got '${got#: }'"
printf 'ok      hot: 5 direct calls, 1 tail call, 2 indirect calls through the GOT\n'

# The negative control, and the one the task names: an import the module names in data and never
# calls must report zero, not one and not nothing.
got="$(sed -n '/^cold$/,+1p' "${W}/ctl.txt" | tail -1)"
[[ ${got} =~ pointer\ 0x[0-9a-f]+\ +0\ site\(s\)$ ]] \
  || die "cold is imported and never called; expected a pointer and 0 sites, got '${got}'"
printf 'ok      cold: imported, its address stored in data, 0 call sites\n'
got="$(counts hotdata)"
[[ ${got} == ": ref 1" ]] || die "hotdata: expected 'ref 1', got '${got#: }'"
printf 'ok      hotdata: an imported object, read once, reported as a reference and not as a call\n'

# A symbol the image does not import at all is a different answer from zero sites: it fails.
if CS "${W}/ctl.so" --symbol sceKernelLoadStartModule >/dev/null 2>&1; then
  die "orbis-callsites accepted a symbol the control module does not import"
fi
printf 'ok      a symbol the module does not import fails, rather than reporting zero sites\n'

# --- 3. the count comes out of the image, not out of this file ------------------------------------
# Without this the section above passes for a tool that prints 5.
got="$(CS "${W}/two.so" --symbol hot --quiet | sed -n 's/.*site(s)//p')"
[[ ${got} == ": call 2" ]] || die "the second control calls hot twice; the tool says '${got#: }'"
printf 'ok      a module that calls hot twice reports 2, so the 5 above is read and not assumed\n'

# --- 4. the containing function ------------------------------------------------------------------
# Every call site must be attributed to the function the C put it in, and .eh_frame is the only
# source for that in a stripped image. a1 holds the five calls, a3 the tail call, b1 the indirect
# pair; if the attribution were "the nearest symbol below" these would still be right, so the
# extents are checked too: no site may fall outside the function it is attributed to.
for fn_n in "a1 5" "a3 1" "b1 2"; do
  set -- ${fn_n}
  n="$(grep -cE "  ${1} 0x[0-9a-f]+\+" "${W}/ctl.txt" || true)"
  [[ ${n} == "$2" ]] || die "expected $2 call site(s) inside ${1}, the report puts ${n} there"
done
printf 'ok      the five calls are in a1, the tail call in a3, the indirect pair in b1\n'
python3 - "${W}/ctl.txt" <<'PY' || die "a call site is reported outside the function it is attributed to"
import re
import sys
bad = []
for line in open(sys.argv[1]):
    m = re.search(r"^\s+\w+\s+0x([0-9a-f]+)\s+\S+ 0x[0-9a-f]+\+0x[0-9a-f]+ \(0x([0-9a-f]+)\.\.0x([0-9a-f]+)\)",
                  line)
    if m:
        at, lo, hi = (int(g, 16) for g in m.groups())
        if not lo <= at < hi:
            bad.append(line.rstrip())
sys.exit(1 if bad else 0)
PY
printf 'ok      every site lies inside the extent .eh_frame gives for its function\n'

# --- 5. a second implementation of the same question ---------------------------------------------
# llvm-objdump piped through grep for the PLT entry's address: cruder, and independent of every line
# of the tool but the address it found. It counts direct branches only, so it is compared against
# call + tail.
plt="$(CS "${W}/ctl.so" --symbol hot --quiet | sed -nE 's/.*plt (0x[0-9a-f]+).*/\1/p')"
[[ -n ${plt} ]] || die "the tool reported no PLT entry for hot"
naive="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -d --no-show-raw-insn "${W}/ctl.so" \
         | grep -cE "	(callq?|jmpq?)	${plt}( <|\$)" || true)"
[[ ${naive} == 6 ]] || die "a grep of the disassembly finds ${naive} direct branches to ${plt}, not 6"
printf 'ok      a grep for %s finds the same 6 direct branches (5 calls + 1 tail)\n' "${plt}"

# --- 6. the licence rule the tool carries --------------------------------------------------------
# NPXS only, and the check is on the path. It is a reminder rather than a guarantee — it cannot see
# through a rename — so what is asserted here is that it fires and that it does not fire on NPXS.
mkdir -p "${W}/CUSA12345" "${W}/NPXS20001"
cp "${W}/ctl.so" "${W}/CUSA12345/eboot.bin"
cp "${W}/ctl.so" "${W}/NPXS20001/eboot.bin"
if CS "${W}/CUSA12345/eboot.bin" --list >/dev/null 2>&1; then
  die "orbis-callsites read an image under CUSA12345; the NPXS-only rule does not hold"
fi
CS "${W}/NPXS20001/eboot.bin" --list >/dev/null 2>&1 \
  || die "orbis-callsites refused an image under NPXS20001, which is in scope"
printf 'ok      a CUSA path is refused, an NPXS path is not\n'

# --- 7. it reports addresses and nothing else ----------------------------------------------------
# The rule in the tool's docstring, as an assertion: one line per call site and no line before it.
# A backward scan of the argument set-up would have to print the instructions it read, and this is
# the check that would fail if someone added one.
lines="$(grep -c '^    ' "${W}/ctl.txt" || true)"
sites="$(CS "${W}/ctl.so" --symbol hot --symbol cold --symbol hotdata --quiet \
         | sed -nE 's/.* ([0-9]+) site\(s\).*/\1/p' | paste -sd+ - | bc)"
[[ ${lines} == "${sites}" ]] \
  || die "the report has ${lines} detail lines for ${sites} call sites; it is printing something else"
printf 'ok      %s detail lines for %s call sites: an address each, no set-up read backwards\n' \
  "${lines}" "${sites}"

# --- 8. the console's own images, if any are cached ----------------------------------------------
# Nothing fetched from a console is in this repository, so these run only where a cache exists. The
# numbers are the ones doc ORB-85 records; a cache from another firmware will differ, which is why a
# mismatch here is reported as a mismatch and not as a failure of the tool.
SPRX="${HOME}/.cache/orbsdk-nids/console/system/common/lib/libSceIme.sprx"
if [[ ! -f ${SPRX} ]]; then
  printf 'skip    no cached console module at %s\n' "${SPRX}"
else
  CS "${SPRX}" --list > "${W}/ime.txt" || die "orbis-callsites failed on ${SPRX}"
  grep -q 'imports     40 undefined symbols, 38 with a PLT entry' "${W}/ime.txt" \
    || { printf 'note    libSceIme.sprx: %s\n' "$(sed -n 3p "${W}/ime.txt")";
         die "libSceIme.sprx is not the image ORB-85 measured (40 imports, 38 with a PLT entry)"; }
  # Two counts from that measurement, and the grep cross-check on the larger of them.
  for sym_n in "printf 80" "__stack_chk_fail 90"; do
    set -- ${sym_n}
    got="$(CS "${SPRX}" --symbol "${1}" --quiet | sed -nE 's/.*: call ([0-9]+).*/\1/p')"
    [[ ${got} == "$2" ]] || die "libSceIme.sprx calls ${1} $2 times, the tool says ${got}"
  done
  plt="$(CS "${SPRX}" --symbol __stack_chk_fail --quiet | sed -nE 's/.*plt (0x[0-9a-f]+).*/\1/p')"
  naive="$("${ORBSDK_LLVM_BIN}/llvm-objdump" -d --no-show-raw-insn "${SPRX}" \
           | grep -cE "	(callq?|jmpq?)	${plt}( <|\$)" || true)"
  [[ ${naive} == 90 ]] || die "a grep finds ${naive} branches to __stack_chk_fail's PLT entry, not 90"
  printf 'ok      libSceIme.sprx: printf 80 calls, __stack_chk_fail 90, and a grep agrees on the 90\n'
  # The negative control on a real image: an import with a data pointer and no PLT entry has no
  # call site, and the tool must say so rather than inventing one.
  got="$(CS "${SPRX}" --symbol Need_sceLibcInternal --quiet | tail -1)"
  [[ ${got} =~ pointer\ 0x[0-9a-f]+\ +0\ site\(s\)$ ]] \
    || die "Need_sceLibcInternal has no PLT entry in libSceIme.sprx; the tool reports '${got}'"
  printf 'ok      libSceIme.sprx: an import named only in data reports a pointer and 0 sites\n'
fi

printf 'PASS    orbis-callsites\n'

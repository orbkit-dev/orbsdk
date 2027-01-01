#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The declarations of Sony's API in the sysroot of the console that ORBSDK_TARGET names are the pinned orbabi's, they
# compile, and every function the runtime calls that they do not declare is listed in undeclared-<target>.txt. decision-32.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/orbabi/check.sh [--update]     --update rewrites the list
set -uo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
UPDATE=0
case "${1:-}" in "") ;; --update) UPDATE=1 ;; *) sed -n '10p' "$0" >&2; exit 2 ;; esac
RC=0
die() { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()  { printf 'ok       %s\n' "$*"; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
INC="${ORBSDK_SYSROOT}/usr/include"
T="${ORBSDK_TARGET}"; CC="${ORBSDK_BIN}/${T}-clang"
bash "${ORBSDK_ROOT}/scripts/fetch-orbabi.sh" --check >/dev/null || incomplete "no pinned orbabi; run scripts/fetch-orbabi.sh"
[[ -x ${CC} && -d ${INC}/${T} ]] || incomplete "no sysroot; run ORBSDK_TARGET=${T} scripts/build-sdk.sh"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
LIST="${ORBSDK_ROOT}/tests/orbabi/undeclared-${T}.txt"

# 1. What is staged is what is pinned, and no other console's headers are beside it.
for d in "${T}" orbabi; do
  out="$(diff -rq -x UNLICENSE -x LICENSE-FreeBSD -x '*.json' -x '*.csv' "${ORBSDK_ORBABI}/include/${d}" "${INC}/${d}")" || die "${d}/ is not the pinned orbabi's: ${out}"
done
for d in orbis prospero stb; do [[ ${d} == "${T}" || ! -e ${INC}/${d} ]] || die "${d}/ is in the sysroot of ${T}"; done
for f in UNLICENSE LICENSE-FreeBSD; do [[ -s ${INC}/${T}/${f} ]] || die "no ${f} beside orbabi's headers"; done
grep -q "orbabi.*${ORBSDK_ORBABI_COMMIT}.*Unlicense" "${ORBSDK_SYSROOT}/NOTICE.md" || die "NOTICE.md does not name orbabi, its commit and its terms"
(( RC )) || ok "the sysroot's ${T}/ and orbabi/ are orbabi ${ORBSDK_ORBABI_COMMIT}, with its terms"

# 2. Every header compiles alone, as C and as C++.
compiles() { # compiles <header>: what the compiler says against it
  "${CC}" -x c -std=c11 -Wall -Werror -fsyntax-only - <<< "#include <$1>" 2>&1 | sed -n "1s|^|$1 as C: |p"
  "${CC}" -x c++ -std=c++17 -Wall -Werror -fsyntax-only - <<< "#include <$1>" 2>&1 | sed -n "1s|^|$1 as C++: |p"
}
export -f compiles; export CC
# A header of orbabi/ refuses a console that does not have its library.
(cd "${INC}" && for h in "${T}"/*.h orbabi/*.h; do [[ ! -f ${T}/${h#*/} ]] || printf '%s\n' "${h}"; done) > "${W}/headers"
n="$(wc -l < "${W}/headers" | tr -d ' ')"
# The control goes the same way as the headers.
{ cat "${W}/headers"; printf 'no_such_header.h\n'; } | xargs -P 8 -I{} bash -c 'compiles {}' > "${W}/refused" || die "the headers were not compiled"
[[ $(grep -c '^no_such_header.h as C' "${W}/refused") == 2 ]] || die "a header that does not compile is not noticed"
while IFS= read -r line; do die "${line}"; done < <(grep -v '^no_such_header.h' "${W}/refused")
(( n > 5 )) || die "only ${n} headers"
(( RC )) || ok "${n} headers compile alone, as C and as C++"

# 3. The gap. The calls are read from the runtime's sources; a name counts when a console exports it. The
# compiler says what is declared.
python3 -B - "${ORBSDK_ROOT}" > "${W}/calls" <<'EOF' || die "the runtime's calls could not be read"
import os, re, sys
root = sys.argv[1]
sys.path.insert(0, root + "/tools/nids")
import db
known = {s["name"] for d in ("nids", "nids/prospero") for m in db.read_all(f"{root}/{d}").values()
         for lib in m["libraries"] for s in lib["symbols"]}
calls = set()
for d, _, fs in os.walk(root + "/runtime"):
    if "/test" in d[len(root):]:
        continue
    for f in fs:
        if f.endswith((".c", ".cpp", ".h")):
            with open(os.path.join(d, f), encoding="utf-8") as h:
                t = re.sub(r'/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\\n])*"', "", h.read(), flags=re.S)
            calls |= set(re.findall(r"\bsce[A-Z]\w*(?=\s*\()", t))
print("\n".join(sorted(calls & known)))
EOF
undeclared() { # undeclared <name list>: the names no orbabi header declares
  { for h in "${INC}/${T}"/*.h; do case "${h}" in *_sys.h|*.names.h) ;; *) printf '#include <%s/%s>\n' "${T}" "$(basename "${h}")" ;; esac; done
    printf 'void probe(void) {\n'; sed 's/.*/  (void)&;/' "$1"; printf '}\n'; } > "${W}/probe.c"
  "${CC}" -std=c11 -ferror-limit=0 -fsyntax-only "${W}/probe.c" 2>&1 \
    | sed -n "s/.*use of undeclared identifier '\([^']*\)'.*/\1/p" | LC_ALL=C sort -u
}
total="$(wc -l < "${W}/calls" | tr -d ' ')"
(( total > 20 )) || die "only ${total} calls found in the runtime"
undeclared "${W}/calls" > "${W}/now"
# The control: a name nobody declares is reported, and nothing else is in the way of the compiler.
{ cat "${W}/calls"; printf 'sceOrbsdkNoSuchFunction\n'; } > "${W}/calls+"
[[ $(undeclared "${W}/calls+" | LC_ALL=C comm -13 "${W}/now" -) == sceOrbsdkNoSuchFunction ]] || die "an undeclared function is not noticed"
if (( UPDATE )); then
  { printf '# Functions the runtime calls that orbabi %s does not declare for %s.\n' "${ORBSDK_ORBABI_COMMIT}" "${T}"
    printf '# Written by tests/orbabi/check.sh --update. A declaration is added in orbdata, never here (decision-32).\n'
    cat "${W}/now"; } > "${LIST}"
fi
grep -v '^#' "${LIST}" > "${W}/listed" 2>/dev/null || true
if d="$(diff "${W}/listed" "${W}/now")"; then
  ok "${total} functions called, $(wc -l < "${W}/now" | tr -d ' ') not declared, all in undeclared-${T}.txt"
  sed 's/^/           /' "${W}/now"
else
  die "undeclared-${T}.txt is out of date (< listed, > now); run with --update:"; printf '%s\n' "${d}" | grep '^[<>]' >&2
fi
(( RC == 0 )) && printf 'PASS    orbabi\n'
exit "${RC}"

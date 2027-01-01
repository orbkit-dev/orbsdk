#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# scripts/env.sh answers the same paths under every shell it supports, refuses the shells it cannot
# serve, and never composes a missing prerequisite into a path. ORB-83.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENVSH="${ROOT}/scripts/env.sh"
RC=0
die()  { printf 'FAILED  %s\n' "$*" >&2; RC=1; }
ok()   { printf 'ok       %s\n' "$*"; }
note() { printf 'note     %s\n' "$*"; }
[[ -r ${ENVSH} ]] || { printf 'INCOMPLETE  no %s\n' "${ENVSH}" >&2; exit 4; }
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

# The variables worth comparing: the ones a wrong root corrupts silently rather than visibly.
VARS=(ORBSDK_ROOT ORBSDK_PORTS ORBSDK_BUILD ORBSDK_SYSROOT ORBSDK_BIN ORBSDK_TOOLCHAIN
      ORBSDK_LLVM_VERSION ORBSDK_LLVM_BIN ORBSDK_FREEBSD ORBSDK_FREEBSD_COMMIT
      ORBSDK_ORBABI ORBSDK_ORBABI_COMMIT)
dump() { # dump <shell> <env.sh path>
  local prog="" v
  for v in "${VARS[@]}"; do prog+="printf '${v}=%s\\n' \"\${${v}:-}\"; "; done
  "$1" -c ". \"$2\"; ${prog}" 2>/dev/null
}

# 1. Every supported shell agrees, and agrees with the checkout this file is in.
#
# ⚠ THIS IS THE REGRESSION TEST, and it is a comparison rather than a pattern match on purpose. The
# bug was not a wrong-looking path: env.sh named `${BASH_SOURCE[0]}`, zsh does not define it,
# `dirname ""` answered `.`, and ORBSDK_ROOT became the PARENT of the checkout. Every derived path was
# a real, plausible, existing-looking path one level up. What surfaced was an awk error about a
# missing llvm.lock, then a host clang compiling for the wrong target. Comparing two shells catches
# that; checking that a path looks sane does not.
bash_out="$(dump bash "${ENVSH}")"
[[ -n ${bash_out} ]] || die "bash sourced env.sh and set nothing"
got="$(sed -n 's/^ORBSDK_ROOT=//p' <<<"${bash_out}")"
[[ ${got} == "${ROOT}" ]] || die "under bash ORBSDK_ROOT is ${got}, this checkout is ${ROOT}"
for s in zsh sh; do
  if ! command -v "${s}" >/dev/null; then note "no ${s} on this host; not compared"; continue; fi
  # Where sh is dash, section 2 has it.
  if [[ ${s} == sh && -z $(sh -c 'printf %s "${BASH_VERSION:-}"') ]]; then note "sh is not bash on this host; not compared"; continue; fi
  other="$(dump "${s}" "${ENVSH}")"
  if [[ ${other} == "${bash_out}" ]]; then ok "${s} agrees with bash on all ${#VARS[@]} paths"
  else
    die "${s} disagrees with bash:"
    diff <(printf '%s\n' "${bash_out}") <(printf '%s\n' "${other}") | sed 's/^/           /' >&2
  fi
done
(( RC )) || ok "ORBSDK_ROOT is this checkout, not its parent"

# 2. A shell that cannot name the file it is sourcing is refused, with the reason.
#
# ⚠ Not "an unsupported shell": the test is for the ONE capability env.sh needs. macOS's /bin/sh is
# bash in POSIX mode and does define BASH_SOURCE while sourcing, so it is in section 1 and not here.
found_posix=0
for s in dash ksh mksh yash; do
  command -v "${s}" >/dev/null || continue
  found_posix=1
  out="$("${s}" -c ". \"${ENVSH}\"; printf 'ROOT=[%s]' \"\${ORBSDK_ROOT:-}\"" 2>&1)"
  grep -q 'bash or zsh' <<<"${out}" || die "${s} was not told which shells env.sh supports: ${out}"
  grep -q 'ROOT=\[\]' <<<"${out}" || die "${s} got a root anyway, so the refusal did not stop it: ${out}"
done
(( found_posix )) && ok "a shell without BASH_SOURCE or ZSH_VERSION is refused by name" \
                  || note "no POSIX-only shell on this host; the refusal branch was not exercised"

# 3. A missing or incomplete lock file stops the caller instead of composing into a path.
#
# ⚠ `~/.orbis/llvm//macos-arm64/bin` is the failure this prevents, and it is not a loud one: nothing
# is there, so a build finds the HOST clang on PATH and produces objects for the wrong target. env.sh
# is copied to a tree with no lock files rather than the locks being moved, because env.sh derives its
# root from its own location and the real checkout must not be touched.
mkdir -p "${W}/bare/scripts"
cp "${ENVSH}" "${W}/bare/scripts/env.sh"
caller() { # caller <expected message fragment> <what>
  cat > "${W}/user.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
source "${W}/bare/scripts/env.sh"
printf 'REACHED with ORBSDK_LLVM_BIN=%s\n' "\${ORBSDK_LLVM_BIN:-}"
EOF
  out="$(bash "${W}/user.sh" 2>&1)"; rc=$?
  (( rc != 0 )) || die "$2: a caller with set -e was not stopped; it printed: ${out}"
  grep -q 'REACHED' <<<"${out}" && die "$2: the caller ran on after the refusal"
  grep -q "$1" <<<"${out}" || die "$2: the message does not name it: ${out}"
}
caller 'no llvm.lock at' 'no lock files'
printf 'tag: llvmorg-1\n' > "${W}/bare/llvm.lock"
printf 'commit: 0123456789abcdef\n' > "${W}/bare/freebsd.lock"
caller 'llvm.lock has no version' 'a lock file without its key'
(( RC )) || ok "a missing or keyless lock stops the caller and never composes into a path"

# 4. The documented rule: sourcing exports nothing, so a child inherits no ORBSDK_ path.
#
# This is checked because the file now claims it in prose, and a claim in prose is what ORB-83 was
# about. tools/orbis-portlib.sh exports the seven its recipe lines need; that is the intended way.
leaked="$(bash -c ". \"${ENVSH}\"; env | grep '^ORBSDK_' | cut -d= -f1" 2>/dev/null | tr '\n' ' ')"
[[ -z ${leaked} ]] && ok "sourcing exports no ORBSDK_ variable, as the file states" \
                   || die "sourcing exported: ${leaked}"

(( RC == 0 )) && printf 'PASS    scripts/env.sh\n'
exit "${RC}"

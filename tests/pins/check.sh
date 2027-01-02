#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Every commit that a recipe, a script or a lock file pins is on a branch of the remote it names, so that
# another person can fetch it. It needs the network. orb-misc.1.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/pins/check.sh
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
[[ $# -eq 0 ]] || { sed -n '10p' "$0" >&2; exit 2; }

export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=15}"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT

# on_remote <url> <branch> <commit> [<checkout>]
# 0: the commit is on the branch  ·  1: it is not  ·  4: the remote does not answer.
# The checkout only lends its objects, to make the fetch small. It cannot make the answer yes: that comes
# from the history of the branch just fetched.
on_remote() {
  local url="$1" branch="$2" commit="$3" lend="${4:-}" ref=HEAD tip repo objects
  [[ ${branch} == HEAD ]] || ref="refs/heads/${branch}"
  tip="$(git ls-remote "${url}" "${ref}" 2>"${W}/err")" || return 4
  tip="${tip%%[[:space:]]*}"
  [[ -n ${tip} ]] || return 1
  [[ ${tip} != "${commit}" ]] || return 0
  repo="$(mktemp -d "${W}/repo.XXXXXX")"
  git init -q --bare "${repo}"
  if [[ -n ${lend} ]] && objects="$(git -C "${lend}" rev-parse --path-format=absolute --git-path objects 2>/dev/null)"; then
    printf '%s\n' "${objects}" > "${repo}/objects/info/alternates"
  fi
  git -C "${repo}" fetch -q --no-tags --filter=tree:0 "${url}" "${ref}" 2>"${W}/err" || return 4
  git -C "${repo}" merge-base --is-ancestor "${commit}" FETCH_HEAD 2>/dev/null || return 1
}

failed=0 silent=0
check() {   # <what> <url> <branch> <commit> [<checkout>]
  local rc=0
  if [[ -z $2 || -z $3 || ! $4 =~ ^[0-9a-f]{40}$ ]]; then
    printf 'FAILED   %s: no remote, no branch or no full commit is written down\n' "$1"; failed=1; return
  fi
  on_remote "$2" "$3" "$4" "${5:-}" || rc=$?
  case ${rc} in
    0) printf 'ok       %s: %s is on %s, %s\n' "$1" "${4:0:12}" "$2" "$3" ;;
    1) printf 'FAILED   %s: %s is not on %s, %s; push it, or move the pin\n' "$1" "${4:0:12}" "$2" "$3"; failed=1 ;;
    *) printf 'no answer %s: %s: %s\n' "$1" "$2" "$(head -1 "${W}/err")"; silent=1 ;;
  esac
}

# 1. The control: a commit that was pushed is found behind the tip, one that was not is refused, and so is
# a branch that does not exist, even when the lending checkout has the commit.
g() { git -C "${W}/work" -c user.name=pins -c user.email=pins@invalid -c commit.gpgsign=false "$@"; }
git init -q --bare "${W}/remote"; git init -q -b topic "${W}/work"
g commit -q --allow-empty -m one; one="$(g rev-parse HEAD)"
g commit -q --allow-empty -m two; g push -q "${W}/remote" topic
g commit -q --allow-empty -m three; three="$(g rev-parse HEAD)"
control() { local want="$1" rc=0; shift; on_remote "$@" || rc=$?; [[ ${rc} == "${want}" ]] || { printf 'FAILED  the control gave %s in place of %s\n' "${rc}" "${want}" >&2; exit 1; }; }
control 0 "file://${W}/remote" topic "${one}" "${W}/work"
control 1 "file://${W}/remote" topic "${three}" "${W}/work"
control 1 "file://${W}/remote" gone "${one}" "${W}/work"
control 4 "file://${W}/nothing" topic "${one}"
printf 'ok       the control: a pushed commit passes, an unpushed one and a missing branch do not\n'

# 2. The recipes that build from a fork: "fork: <url> branch <name> ...".
field() { sed -n "s/^$2:[[:space:]]*//p" "$1" | head -1; }
n=0
for r in "${ORBSDK_ROOT}"/ports/libraries/*.recipe; do
  fork="$(field "${r}" fork)"; pin="$(field "${r}" pin)"
  [[ -n ${fork}${pin} ]] || continue
  n=$((n+1)); read -r url word branch _ <<<"${fork}"
  [[ ${word} == branch ]] || branch=""
  case "$(field "${r}" source)" in
    "\$ORBSDK_MESA_SRC") lend="${ORBSDK_MESA_SRC}" ;; "\$ORBSDK_SDL2_SRC") lend="${ORBSDK_SDL2_SRC}" ;; *) lend="" ;;
  esac
  check "ports/libraries/$(basename "${r}")" "${url}" "${branch}" "${pin}" "${lend}"
done
(( n > 0 )) || { printf 'FAILED  no recipe names a fork\n' >&2; exit 1; }

# 3. PkgTool's fork, in the script that builds it.
s="${ORBSDK_ROOT}/scripts/build-pkgtool.sh"
var() { sed -n "s/^$1=\"\{0,1\}\([^\"[:space:]]*\).*/\1/p" "${s}" | head -1; }
check scripts/build-pkgtool.sh "$(var FORK)" "$(var FORK_BRANCH)" "$(var PIN)" "${ORBSDK_LIBORBISPKG_SRC}"

# 4. The lock files that name a git repository. Without a branch line, it is the remote's default branch.
for l in freebsd orbabi; do
  f="${ORBSDK_ROOT}/${l}.lock"; branch="$(field "${f}" branch)"
  check "${l}.lock" "$(field "${f}" source)" "${branch:-HEAD}" "$(field "${f}" commit)"
done

(( ! failed )) || exit 1
(( ! silent )) || { printf 'INCOMPLETE  a remote did not answer\n' >&2; exit 4; }

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Apply orbsdk's patch series to a checkout, or check that they still apply. doc-14. A series is
# ports/<program>/patches/<project>, or patches-unused/ for one that nothing builds yet.
#
#   tools/orbis-patch.sh apply  <program>/<project> <srcdir>   apply every patch SERIES names, in order
#   tools/orbis-patch.sh check  <program>/<project>            shallow-clone SERIES' ref and dry-run
#   tools/orbis-patch.sh check  --all                         every series
#   tools/orbis-patch.sh list   <program>/<project>            the series as this script reads it
#   tools/orbis-patch.sh debt                                 every patch and the route by which it leaves
#
# Exit codes: 0 applied or clean · 1 a patch would not apply · 2 usage or a missing series · 3 the
# network or a clone failed, so "stale" and "GitHub was down" are told apart.
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"
REG="${ORBSDK_ROOT}/ports"
[[ -d "$REG" ]] || { echo "orbis-patch: no patch registry at $REG" >&2; exit 2; }
# One temporary root, removed on exit (a RETURN trap on a local fires again in the caller).
TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

log(){  printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok(){   printf '   \033[1;32mok\033[0m   %s\n' "$*"; }
err(){  printf '\033[1;31mXX\033[0m %s\n' "$*" >&2; }

# One parser, used by every mode. (doc-14)
series_get(){ # <series file> <key>
  sed -n "s/[[:space:]]*#.*//; s/^$2:[[:space:]]*//p" "$1" | sed '/^$/d' | head -1
}
series_patches(){ # <series file> -> patch file names in order
  sed -n 's/[[:space:]]*#.*//; s/^patch:[[:space:]]*//p' "$1" | sed '/^$/d'
}

series_name(){ sed 's|^\./||; s|/patches\(-unused\)\{0,1\}/|/|; s|/SERIES$||'; } # <path of a SERIES> -> <program>/<project>
resolve(){ # <program>/<project>
  local d="$REG/${1%%/*}/patches/${1#*/}"
  [[ -d "$d" ]] || d="$REG/${1%%/*}/patches-unused/${1#*/}"
  [[ -d "$d" ]] || { err "no such series: $1 (looked in $d)"; exit 2; }
  [[ -f "$d/SERIES" ]] || { err "$1 has no SERIES file"; exit 2; }
  printf '%s\n' "$d"
}

cmd_list(){
  local d; d="$(resolve "$1")"
  printf 'upstream: %s\nref: %s\npatches:\n' "$(series_get "$d/SERIES" upstream)" "$(series_get "$d/SERIES" ref)"
  series_patches "$d/SERIES" | sed 's/^/  /'
}

cmd_apply(){
  local d src n=0; d="$(resolve "$1")"; src="$2"
  [[ -d "$src" ]] || { err "not a directory: $src"; exit 2; }
  # Name order from series, not from the glob. (doc-14)
  while read -r p; do
    [[ -n "$p" ]] || continue
    [[ -f "$d/$p" ]] || { err "$1: SERIES names $p and it is not there"; exit 2; }
    if git -C "$src" apply --whitespace=nowarn "$d/$p"; then
      n=$((n+1))
    else
      err "$1: $p would not apply to $src"; exit 1
    fi
  done < <(series_patches "$d/SERIES")
  ok "$1: $n patch(es) applied to $src"
}

cmd_check_one(){
  local d up ref tmp rc=0; d="$(resolve "$1")"
  up="$(series_get "$d/SERIES" upstream)"; ref="$(series_get "$d/SERIES" ref)"
  [[ -n "$up" && -n "$ref" ]] || { err "$1: SERIES has no upstream/ref"; return 2; }
  tmp="$TMPROOT/$(printf '%s' "$1" | tr '/' '_')"; rm -rf "$tmp"; mkdir -p "$tmp"
  log "$1: $up @ $ref"
  # Submodules are opt-in per series, and skipping them looks exactly like a stale patch. (doc-14)
  local sm; sm="$(series_get "$d/SERIES" submodules)"
  local clone_args=(--depth 1 --branch "$ref")
  if [[ "$sm" == recursive ]]; then
    clone_args+=(--recurse-submodules --shallow-submodules)
  else
    clone_args+=(--recurse-submodules=no)
  fi
  if [[ $ref =~ ^[0-9a-f]{40}$ ]]; then   # a commit; no series that names one patches a submodule of it
    if ! { git init -q "$tmp/src" && git -C "$tmp/src" fetch -q --depth 1 "$up" "$ref" && git -C "$tmp/src" checkout -q FETCH_HEAD; } 2>"$tmp/clone.log"; then
      err "$1: fetch failed - $(tail -1 "$tmp/clone.log")"; return 3
    fi
  elif ! git clone -q "${clone_args[@]}" "$up" "$tmp/src" 2>"$tmp/clone.log"; then
    err "$1: clone failed - $(tail -1 "$tmp/clone.log")"; return 3
  fi
  local sha; sha="$(git -C "$tmp/src" rev-parse --short HEAD)"
  while read -r p; do
    [[ -n "$p" ]] || continue
    # --check is a dry run; sequential state matters, so apply for real as we go.
    if git -C "$tmp/src" apply --whitespace=nowarn "$d/$p" 2>"$tmp/apply.log"; then
      ok "$p"
    else
      err "$1: $p does not apply to $ref ($sha) - $(head -1 "$tmp/apply.log")"; rc=1
    fi
  done < <(series_patches "$d/SERIES")
  [[ $rc -eq 0 ]] && ok "$1: whole series applies to $ref ($sha)"
  return $rc
}

# THE FIELD THIS READS IS THE POINT OF THE REGISTRY, not decoration. (doc-14)
cmd_debt(){
  local total=0 leaving=0
  printf '%-34s %-30s %s\n' SERIES EXIT PATCH
  while read -r sf; do
    local proj; proj="$(series_name <<<"$sf")"
    local patch="" route=""
    while IFS= read -r line; do
      case "$line" in
        patch:*) patch="${line#patch:}"; patch="${patch## }" ;;
        *exit:*) route="${line#*exit:}"; route="${route## }"
                 total=$((total+1))
                 [[ "$route" == none ]] || leaving=$((leaving+1))
                 printf '%-34s %-30s %s\n' "$proj" "$route" "$patch" ;;
      esac
    done < "$REG/$sf"
  done < <(cd "$REG" && find . -name SERIES -print | LC_ALL=C sort)
  printf '\n%s patch(es); %s have an exit, %s are kernel truth or a product decision and stay.\n' \
         "$total" "$leaving" "$((total-leaving))"
  # Grouped, because the useful question is "what would deleting one thing buy".
  printf '\nby route:\n'
  while read -r sf; do sed -n 's/[[:space:]]*exit:[[:space:]]*//p' "$REG/$sf"; done \
    < <(cd "$REG" && find . -name SERIES -print) \
    | grep -v '^why' | LC_ALL=C sort | uniq -c | sort -rn | sed 's/^/  /'
}

# A clone that failed is not a pass, and this function used to say it was. (doc-14)
cmd_check_all(){
  local rc=0 s one
  while read -r s; do
    cmd_check_one "$s" || {
      one=$?
      if [[ $one -eq 3 ]]; then
        [[ $rc -eq 0 ]] && rc=3
      else
        rc=1
      fi
      }
  done < <(cd "$REG" && find . -name SERIES -print | series_name | LC_ALL=C sort)
  [[ $rc -eq 3 ]] && err "at least one upstream could not be reached - this run proved nothing about those series"
  return $rc
}

case "${1:-}" in
  apply) [[ $# -eq 3 ]] || { err "usage: orbis-patch.sh apply <program>/<project> <srcdir>"; exit 2; }
         cmd_apply "$2" "$3" ;;
  debt)  cmd_debt ;;
  check) if [[ "${2:-}" == --all ]]; then cmd_check_all; else
           [[ $# -eq 2 ]] || { err "usage: orbis-patch.sh check <program>/<project>|--all"; exit 2; }
           cmd_check_one "$2"; fi ;;
  list)  [[ $# -eq 2 ]] || { err "usage: orbis-patch.sh list <program>/<project>"; exit 2; }
         cmd_list "$2" ;;
  *)     sed -n '2,14p' "$0"; exit 2 ;;
esac

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The SDK's archive from nothing but this checkout: fetch what the lock files and the recipes pin, build for both
# consoles, run the checks, and package. ORB-52, doc-55.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   ci/build.sh [step]...      fetch sdk libraries checks archive        all of them, in this order, when none is named
#
# Our forks go beside the checkout, where scripts/env.sh looks for them. One that is there is used as it is.
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
cd "${ORBSDK_ROOT}"
[[ ${ORBSDK_TARGET} == orbis ]] || die "this builds for both consoles; run it without ORBSDK_TARGET"

at() { # at <directory> <address> <commit>
  [[ ! -e $1 ]] || return 0
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "$2" "$3" && git -C "$1" -c advice.detachedHead=false checkout -q FETCH_HEAD || die "cannot fetch $3 from $2"
  printf 'ok       %s at %s\n' "$1" "${3:0:12}"
}
fork() { at "$1" "$(sed -nE 's/^fork: ([^ ]+).*/\1/p' "ports/libraries/$2.recipe")" "$(sed -n 's/^pin: //p' "ports/libraries/$2.recipe")"; }
both() { local t; for t in orbis prospero; do ORBSDK_TARGET="${t}" "$@"; done; }

step_fetch() {
  # The tools that Mesa's build takes from nix. First, because a failure here is then known in minutes; doc-55.
  local try
  for try in 1 2 3; do
    nix develop "${ORBSDK_NIXPKGS}#mesa" --command true && break
    (( try < 3 )) || die "nix cannot fetch the tools for Mesa"
    sleep 30
  done
  scripts/fetch-llvm.sh
  # A server has little disk, and this archive is unpacked now.
  [[ -z ${GITHUB_ACTIONS:-} ]] || rm -f "${ORBSDK_CACHE:?}"/downloads/LLVM-*
  scripts/fetch-freebsd.sh
  scripts/fetch-orbabi.sh
  fork "${ORBSDK_MESA_SRC}" orbis-mesa
  fork "${ORBSDK_SDL2_SRC}" sdl2
  at "${ORBSDK_LIBORBISPKG_SRC}" "$(sed -n 's/^FORK="\(.*\)"/\1/p' scripts/build-pkgtool.sh)" "$(sed -n 's/^PIN=//p' scripts/build-pkgtool.sh)"
}
step_sdk() { both scripts/build-sdk.sh; }
step_libraries() { scripts/build-pkgtool.sh; both tools/orbis-portlib.sh build --all; }
step_checks() { tests/run.sh; }
step_archive() { tests/sdk/check.sh; }

[[ $# -gt 0 ]] || set -- fetch sdk libraries checks archive
for s in "$@"; do declare -F "step_${s}" >/dev/null || { orbsdk_usage "$0" >&2; exit 2; }; done
for s in "$@"; do
  # A group folds in GitHub's log.
  printf '%s%s\n' "${GITHUB_ACTIONS:+::group::}" "${s}"
  start="${SECONDS}"
  "step_${s}"
  printf '%sok       %s in %d s\n' "${GITHUB_ACTIONS:+::endgroup::
}" "${s}" "$((SECONDS - start))"
done

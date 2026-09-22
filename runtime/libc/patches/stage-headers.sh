#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Stage a patched copy of a FreeBSD include tree for the libc build. ORB-57.
#
#   usage: stage-headers.sh <freebsd checkout> <staging dir> <tree> <patch>...
#
# The whole tree is copied, then each patch is applied inside the copy. A copy of the whole tree is
# what it takes: jemalloc's headers include each other by bare name ("jemalloc_internal_defs.h"),
# which the compiler resolves next to the including file, so a patched file alone on the include
# path is never reached.
set -euo pipefail
FB="${1:?usage: stage-headers.sh <freebsd> <out> <tree> <patch>...}"; OUT="${2:?}"; TREE="${3:?}"; shift 3

rm -rf "${OUT}"
mkdir -p "${OUT}"
cp -R "${FB}/${TREE}/." "${OUT}/"
chmod -R u+w "${OUT}"
for p in "$@"; do
  # The patch names paths from the checkout's root; strip the tree prefix it shares with the copy.
  target="$(awk '/^\+\+\+ b\//{ sub("^\\+\\+\\+ b/", ""); print; exit }' "${p}")"
  case "${target}" in
    "${TREE}"/*) ;;
    *) continue ;;
  esac
  rel="${target#"${TREE}"/}"
  patch -s "${OUT}/${rel}" < <(sed -e "s|^--- a/${TREE}/|--- a/|" -e "s|^+++ b/${TREE}/|+++ b/|" "${p}") \
    || { printf 'stage-headers.sh: %s does not apply to %s\n' "${p}" "${rel}" >&2; exit 1; }
done

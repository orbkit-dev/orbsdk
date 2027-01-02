#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The sources of a program that ports/<program> builds: upstream's pinned commit with our patches. decision-35.
# Prints the directory. Its name has a hash of the pins and the patches, so it is made once and then only read.
#
#   scripts/port-source.sh <program>
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
[[ $# -eq 1 ]] || { sed -n '8p' "$0" >&2; exit 2; }
P="${ORBSDK_ROOT}/ports/$1/patches"
[[ -d ${P} ]] || { printf 'no ports/%s/patches\n' "$1" >&2; exit 2; }
get() { sed -n "s/^$2:[[:space:]]*//p" "$1/SERIES" | head -1; }

KEY="$(cd "${P}" && find . -type f | LC_ALL=C sort | while read -r f; do printf '%s ' "${f}"; git hash-object --no-filters "${f}"; done \
  | git hash-object --stdin | cut -c1-12)"
DIR="${ORBSDK_CACHE}/src/$1-${KEY}"
[[ ! -d ${DIR} ]] || { printf '%s\n' "${DIR}"; exit 0; }

mkdir -p "${ORBSDK_CACHE}/src"
TMP="$(mktemp -d "${ORBSDK_CACHE}/src/.$1.XXXXXX")"; trap 'rm -rf "${TMP}"' EXIT
main=""
for d in "${P}"/*/; do d="${d%/}"; [[ $(get "${d}" into) != . ]] || main="${d}"; done
[[ -n ${main} ]] || die "no series in ${P} says into: ."
url="$(get "${main}" upstream)"; ref="$(get "${main}" ref)"
printf 'fetching %s at %s\n' "${url}" "${ref}" >&2
git -C "${TMP}" init -q
git -C "${TMP}" remote add origin "${url}"
git -C "${TMP}" fetch -q --depth 1 origin "${ref}" || die "cannot fetch ${ref} from ${url}"
git -C "${TMP}" -c advice.detachedHead=false checkout -q FETCH_HEAD
[[ $(get "${main}" submodules) != recursive ]] \
  || git -C "${TMP}" submodule --quiet update --init --recursive --depth 1 --jobs 4 >&2 || die "a submodule cannot be fetched"
for d in "${P}"/*/; do
  d="${d%/}"; into="$(get "${d}" into)"
  [[ -n ${into} ]] || die "$(basename "${d}"): its SERIES has no into:"
  [[ ${into} != none ]] || continue   # a library that the port builds by itself
  into="${TMP}/${into}"
  [[ $(git -C "${into}" rev-parse HEAD) == "$(get "${d}" ref)" ]] || die "$(basename "${d}") is not at the commit that its SERIES names"
  "${ORBSDK_ROOT}/tools/orbis-patch.sh" apply "$1/$(basename "${d}")" "${into}" >&2
done
# Not mv, which puts the directory into one that another build has made in the meantime.
python3 -c 'import os, sys; os.rename(*sys.argv[1:])' "${TMP}" "${DIR}" 2>/dev/null || [[ -d ${DIR} ]] || die "cannot make ${DIR}"
printf '%s\n' "${DIR}"

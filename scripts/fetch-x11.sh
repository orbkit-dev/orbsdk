#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Put X.Org's headers that x11.lock names into <build>/x11/include, for runtime/x11.
#
#   scripts/fetch-x11.sh
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
[[ $# -eq 0 ]] || { sed -n '7p' "$0" >&2; exit 2; }
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
if   command -v sha256sum >/dev/null; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum    >/dev/null; then sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else incomplete "neither sha256sum nor shasum is available"; fi

# An installed SDK has them beside runtime/x11.
(( ! ORBSDK_INSTALLED )) || exit 0
LOCK="${ORBSDK_ROOT}/x11.lock"; OUT="${ORBSDK_BUILD}/x11"; DOWNLOADS="${ORBSDK_CACHE}/downloads"
if cmp -s "${LOCK}" "${OUT}/x11.lock"; then printf 'ok       %s\n' "${OUT}/include"; exit 0; fi

W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
mkdir -p "${DOWNLOADS}" "${W}/src" "${W}/x11/include" "${W}/x11/licenses"
while read -r _ url want; do
  f="${DOWNLOADS}/$(basename "${url}")"
  if [[ ! -f ${f} || $(sha256 "${f}") != "${want}" ]]; then
    curl --fail --silent --show-error --location --retry 3 --output "${f}.part" "${url}" || die "cannot download ${url}"
    [[ $(sha256 "${f}.part") == "${want}" ]] || die "${url} does not have the checksum in x11.lock"
    mv "${f}.part" "${f}"
  fi
  tar -xf "${f}" -C "${W}/src"
done < <(grep '^archive:' "${LOCK}")

while read -r _ h; do
  mkdir -p "${W}/x11/include/$(dirname "${h}")"
  found="$(find "${W}/src" -path "*/include/${h}")"
  [[ -n ${found} && ${found} != *$'\n'* ]] || die "${h} is not in the archives once"
  cp "${found}" "${W}/x11/include/${h}"
done < <(grep '^header:' "${LOCK}")
for d in "${W}"/src/*/; do
  l="${W}/x11/licenses/$(basename "${d}")"; mkdir "${l}"; cp "${d}"COPYING* "${l}/"
done
cp "${LOCK}" "${W}/x11/x11.lock"
rm -rf "${OUT}"; mkdir -p "${ORBSDK_BUILD}"; mv "${W}/x11" "${OUT}"
printf 'ok       %s\n' "${OUT}/include"

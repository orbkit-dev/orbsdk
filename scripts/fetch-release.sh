#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The sources of a portlib that upstream publishes as an archive: ports/<name>.recipe has the address (upstream), the
# hash (upstream-sha256) and the version. Prints the directory, ${ORBSDK_CACHE}/src/<archive's name>.
#
#   scripts/fetch-release.sh <name>
#   scripts/fetch-release.sh <name> <address> <sha256>     an archive without a recipe; prints ${ORBSDK_CACHE}/src/<name>
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
die()        { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
[[ $# -eq 1 || $# -eq 3 ]] || { sed -n '8,9p' "$0" >&2; exit 2; }

if [[ $# -eq 3 ]]; then URL="$2"; SHA256="$3"
else
  RECIPE="${ORBSDK_ROOT}/ports/$1.recipe"
  [[ -f ${RECIPE} ]] || { printf 'no ports/%s.recipe\n' "$1" >&2; exit 2; }
  URL="$(sed -n 's/^upstream: *//p' "${RECIPE}")"; SHA256="$(sed -n 's/^upstream-sha256: *//p' "${RECIPE}")"
fi
[[ -n ${URL} && ${#SHA256} -eq 64 ]] || incomplete "$1 has no address or hash"
if   command -v sha256sum >/dev/null; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum    >/dev/null; then sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else incomplete "neither sha256sum nor shasum is available; cannot verify a download"; fi

FILE="${URL##*/}"; SRC="${ORBSDK_CACHE}/src/${FILE%.tar.*}"; DL="${ORBSDK_CACHE}/downloads/${FILE}"
[[ $# -eq 1 ]] || { SRC="${ORBSDK_CACHE}/src/$1"; DL="${ORBSDK_CACHE}/downloads/$1-${FILE}"; }
[[ ! -d ${SRC} ]] || { printf '%s\n' "${SRC}"; exit 0; }
mkdir -p "${ORBSDK_CACHE}/downloads" "${ORBSDK_CACHE}/src"
stage="$(mktemp -d "${ORBSDK_CACHE}/src/.$1.XXXXXX")"; trap 'rm -rf "${stage}"' EXIT
if [[ ! -f ${DL} || $(sha256 "${DL}") != "${SHA256}" ]]; then
  printf 'fetch    %s\n' "${URL}" >&2
  curl --fail --silent --show-error --location --retry 3 --output "${stage}/${FILE}" "${URL}" || die "cannot download ${URL}"
  got="$(sha256 "${stage}/${FILE}")"
  [[ ${got} == "${SHA256}" ]] || die "${URL} has the hash ${got}, and not ${SHA256}"
  mv "${stage}/${FILE}" "${DL}"
fi
mkdir "${stage}/tree"; tar -xf "${DL}" -C "${stage}/tree"
top="$(find "${stage}/tree" -mindepth 1 -maxdepth 1)"
[[ -d ${top} ]] || die "${FILE} has more than one top-level entry"
# Two builds at once may both get here; the first one's directory is as good.
mv "${top}" "${SRC}" 2>/dev/null || [[ -d ${SRC} ]] || die "cannot make ${SRC}"
printf '%s\n' "${SRC}"

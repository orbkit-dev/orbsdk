#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Fetch the pinned LLVM toolchain and source. See decision-8 and llvm.lock.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
# "incomplete" means a check could not run, and is never silently a pass.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK="${ROOT}/llvm.lock"
CACHE="${ORBIS_CACHE:-${HOME}/.orbis}"

usage() { cat >&2 <<EOF
usage: fetch-llvm.sh [--check] [--source-only] [--toolchain-only] [--print-root]

  --check          verify what is already present; download nothing
  --source-only    fetch only llvm-project-<v>.src.tar.xz
  --toolchain-only fetch only the binary toolchain for this host
  --print-root     print the toolchain root and exit
EOF
exit 2; }

die()  { printf '%s\n' "$*" >&2; exit 1; }
incomplete() { printf '%s\n' "$*" >&2; exit 4; }

# --- the lock file is the only source of truth -------------------------------

[[ -r ${LOCK} ]] || incomplete "no llvm.lock at ${LOCK}"

# value of KEY at top level, or inside [SECTION] when given
lock() { # lock <key> [section]
  awk -v key="$1" -v sect="${2:-}" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    /^\[/ { cur = substr($0, 2, index($0, "]") - 2); next }
    {
      sub(/^[[:space:]]+/, "")
      k = $0; sub(/:.*$/, "", k)
      v = $0; sub(/^[^:]*:[[:space:]]*/, "", v)
      if (k == key && cur == sect) { print v; exit }
    }' "${LOCK}"
}

VERSION="$(lock version)"; [[ -n ${VERSION} ]] || incomplete "llvm.lock has no version"
TAG="$(lock tag)";         [[ -n ${TAG}     ]] || incomplete "llvm.lock has no tag"
read -ra KEEP <<<"$(lock keep)"; read -ra KEEP_SRC <<<"$(lock keep source)"
[[ ${#KEEP[@]} -gt 0 && ${#KEEP_SRC[@]} -gt 0 ]] || incomplete "llvm.lock has no keep"
BASE="https://github.com/llvm/llvm-project/releases/download/${TAG}"

# --- host -------------------------------------------------------------------

case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              HOST=macos-arm64 ;;
  Linux/x86_64)              HOST=linux-x64   ;;
  Linux/aarch64|Linux/arm64) HOST=linux-arm64 ;;
  Darwin/x86_64) die "no official macOS x86_64 asset is published for LLVM ${VERSION};
see the note at the end of llvm.lock" ;;
  *) die "unsupported host $(uname -s)/$(uname -m); add a [toolchain.*] entry to llvm.lock first" ;;
esac

SRC_DIR="${CACHE}/llvm/${VERSION}/src"
TC_DIR="${CACHE}/llvm/${VERSION}/${HOST}"

# --- checksums --------------------------------------------------------------

if   command -v sha256sum >/dev/null 2>&1; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum    >/dev/null 2>&1; then sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else incomplete "neither sha256sum nor shasum is available; cannot verify a download"
fi

verify() { # verify <file> <expected>
  local got; got="$(sha256 "$1")"
  [[ ${got} == "$2" ]] || die "checksum mismatch for $(basename "$1")
  expected $2
  got      ${got}
The file is left in place for inspection. Delete it to retry."
}

# --- arguments --------------------------------------------------------------

CHECK_ONLY=0; WANT_SRC=1; WANT_TC=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)          CHECK_ONLY=1 ;;
    --source-only)    WANT_TC=0 ;;
    --toolchain-only) WANT_SRC=0 ;;
    --print-root)     printf '%s\n' "${TC_DIR}"; exit 0 ;;
    -h|--help)        usage ;;
    *) printf 'unknown option: %s\n' "$1" >&2; usage ;;
  esac
  shift
done

# --- fetch ------------------------------------------------------------------

# Extract into a staging directory and re-root on a file the archive must contain,
# rather than trusting --strip-components to match somebody else's layout.
fetch() { # fetch <section> <dest> <anchor> <path to unpack>...
  local sect="$1" dest="$2" anchor="$3"; shift 3
  local file want top dl

  file="$(lock file "${sect}")"; want="$(lock sha256 "${sect}")"
  [[ -n ${file} && -n ${want} ]] || incomplete "llvm.lock has no [${sect}] file/sha256"
  want="${want#sha256:}"

  if [[ -e ${dest}/${anchor} ]]; then
    printf 'have   %s\n' "${dest}"
    return 0
  fi

  mkdir -p "${CACHE}/downloads"
  dl="${CACHE}/downloads/${file}"

  if [[ -e ${dl} && "$(sha256 "${dl}")" == "${want}" ]]; then
    printf 'have   %s (cached archive)\n' "${file}"
  else
    (( CHECK_ONLY )) && incomplete "${file} is not present and --check may not download"
    printf 'fetch  %s\n' "${file}"
    curl --fail --location --retry 3 --continue-at - \
         --output "${dl}.part" "${BASE}/${file}"
    mv "${dl}.part" "${dl}"
    verify "${dl}" "${want}"
  fi

  printf 'unpack %s\n' "${file}"
  stage="$(mktemp -d "${CACHE}/.stage.XXXXXX")"
  trap 'rm -rf "${stage}"' EXIT
  # The one directory in the archive has the name of the file.
  tar -xf "${dl}" -C "${stage}" "${@/#/${file%.tar.xz}/}"

  # exactly one top-level entry, and it must carry the anchor
  top="$(find "${stage}" -mindepth 1 -maxdepth 1)"
  [[ $(printf '%s\n' "${top}" | wc -l) -eq 1 ]] || die "${file} has more than one top-level entry"
  [[ -e ${top}/${anchor} ]] || die "${file} does not contain ${anchor}; wrong archive?"

  rm -rf "${dest}"
  mkdir -p "$(dirname "${dest}")"
  mv "${top}" "${dest}"
  rmdir "${stage}"
  printf 'ok     %s\n' "${dest}"
}

printf 'llvm   %s (%s)  host %s\n' "${VERSION}" "${TAG}" "${HOST}"

(( WANT_SRC )) && fetch source              "${SRC_DIR}" "llvm/CMakeLists.txt" "${KEEP_SRC[@]}"
(( WANT_TC  )) && fetch "toolchain.${HOST}" "${TC_DIR}"  "bin/clang" "${KEEP[@]}"

# --- prove it is the version the lock file names ----------------------------

if (( WANT_TC )); then
  got="$("${TC_DIR}/bin/clang" --version | sed -n '1s/.*version \([0-9.]*\).*/\1/p')"
  [[ ${got} == "${VERSION}" ]] || die "${TC_DIR}/bin/clang reports ${got}, llvm.lock says ${VERSION}"
  printf 'clang  %s verified\n' "${got}"
fi

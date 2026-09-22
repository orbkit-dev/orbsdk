#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Finish an unpacked orbsdk: put the pinned LLVM at <root>/llvm and create <root>/portlibs. ORB-16.
#
#   tar -xf orbsdk-<version>-<host>.tar.zst && orbsdk-<version>-<host>/install.sh
#
# The LLVM is the official release named in share/orbsdk/llvm.lock, checked against its sha256. A copy
# already in ${ORBIS_CACHE:-~/.orbis}/llvm/<version>/<host> is cloned instead of downloaded (a
# copy-on-write clone where the filesystem has one). Exit codes: 0 ok · 1 failed · 4 incomplete.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK="${ROOT}/share/orbsdk/llvm.lock"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
[[ -f ${LOCK} ]] || die "no ${LOCK}; run this from an unpacked orbsdk"

case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              HOST=macos-arm64 ;;
  Linux/x86_64)              HOST=linux-x64 ;;
  Linux/aarch64|Linux/arm64) HOST=linux-arm64 ;;
  *) printf 'INCOMPLETE  no LLVM release pinned for %s\n' "$(uname -sm)" >&2; exit 4 ;;
esac
# value of KEY at top level, or inside [SECTION]
lock() { awk -v s="$2" -v k="$1" '/^\[/{cur=$0; gsub(/[][]/,"",cur); next}
  (s=="" && cur=="" || cur==s) && $1==k":" {sub(/^[^:]*: */,""); print; exit}' "${LOCK}"; }
VER="$(lock version "")"; TAG="$(lock tag "")"
FILE="$(lock file "toolchain.${HOST}")"; SUM="$(lock sha256 "toolchain.${HOST}")"
[[ -n ${VER} && -n ${FILE} && -n ${SUM} ]] || die "llvm.lock names no toolchain for ${HOST}"

if [[ -x ${ROOT}/llvm/bin/clang ]]; then
  printf 'ok       LLVM %s already at %s/llvm\n' "${VER}" "${ROOT}"
else
  CACHED="${ORBIS_CACHE:-${HOME}/.orbis}/llvm/${VER}/${HOST}"
  rm -rf "${ROOT}/llvm.part"
  if [[ -x ${CACHED}/bin/clang ]]; then
    if [[ $(uname -s) == Darwin ]]; then cp -Rc "${CACHED}" "${ROOT}/llvm.part"
    else cp -R --reflink=auto "${CACHED}" "${ROOT}/llvm.part"; fi
    printf 'ok       LLVM %s cloned from %s\n' "${VER}" "${CACHED}"
  else
    DL="${ROOT}/${FILE}"
    curl --fail --location --retry 3 -o "${DL}" "https://github.com/llvm/llvm-project/releases/download/${TAG}/${FILE}" \
      || die "download of ${FILE} failed"
    [[ $(shasum -a 256 "${DL}" | cut -d' ' -f1) == "${SUM}" ]] || die "${FILE} does not match llvm.lock's sha256"
    mkdir -p "${ROOT}/llvm.part"
    tar -xf "${DL}" -C "${ROOT}/llvm.part" --strip-components=1 || die "could not unpack ${FILE}"
    rm -f "${DL}"
    printf 'ok       LLVM %s downloaded and checked\n' "${VER}"
  fi
  [[ -x ${ROOT}/llvm.part/bin/clang ]] || die "the LLVM at ${ROOT}/llvm.part has no bin/clang"
  mv "${ROOT}/llvm.part" "${ROOT}/llvm"
fi

mkdir -p "${ROOT}/portlibs"   # present already when the archive carries the portlibs
"${ROOT}/bin/orbis-clang" --version >/dev/null || die "orbis-clang does not run"
printf 'ok       orbsdk %s at %s\n' "$(cat "${ROOT}/share/orbsdk/VERSION")" "${ROOT}"
printf '         %s/bin/orbis-cmake -S <project> -B build  ·  CC=%s/bin/orbis-clang\n' "${ROOT}" "${ROOT}"

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Finish an unpacked orbsdk: put the pinned LLVM at <root>/llvm. ORB-16.
#
#   tar -xf orbsdk-<version>-<host>.tar.zst && orbsdk-<version>-<host>/install.sh
#
# The LLVM is the official release named in share/orbsdk/llvm.lock, checked against its sha256. A copy
# already in ${ORBIS_CACHE:-~/.orbis}/llvm/<version>/<host> is used instead of a download. Only the files
# that the lock file names under keep are unpacked. Exit codes: 0 ok · 1 failed · 4 incomplete.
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
if command -v sha256sum >/dev/null 2>&1; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
else sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }; fi
# value of KEY at top level, or inside [SECTION]
lock() { awk -v s="$2" -v k="$1" '/^\[/{cur=$0; gsub(/[][]/,"",cur); next}
  (s=="" && cur=="" || cur==s) && $1==k":" {sub(/^[^:]*: */,""); print; exit}' "${LOCK}"; }
VER="$(lock version "")"; TAG="$(lock tag "")"
FILE="$(lock file "toolchain.${HOST}")"; SUM="$(lock sha256 "toolchain.${HOST}")"
read -ra KEEP <<<"$(lock keep "")"
[[ -n ${VER} && -n ${FILE} && -n ${SUM} && ${#KEEP[@]} -gt 0 ]] || die "llvm.lock names no toolchain for ${HOST}"

if [[ -x ${ROOT}/llvm/bin/clang ]]; then
  printf 'ok       LLVM %s already at %s/llvm\n' "${VER}" "${ROOT}"
else
  CACHED="${ORBIS_CACHE:-${HOME}/.orbis}/llvm/${VER}/${HOST}"
  rm -rf "${ROOT}/llvm.part"
  if [[ -x ${CACHED}/bin/clang ]]; then
    mkdir "${ROOT}/llvm.part"
    (cd "${CACHED}" && tar -cf - "${KEEP[@]}") | tar -xf - -C "${ROOT}/llvm.part" || die "could not copy ${CACHED}"
    printf 'ok       LLVM %s copied from %s\n' "${VER}" "${CACHED}"
  else
    DL="${ROOT}/${FILE}"
    printf 'download LLVM %s from the LLVM project, 1.5 to 1.9 GB\n' "${VER}" >&2
    BAR=(--silent --show-error); [[ ! -t 2 ]] || BAR=(--progress-bar)
    curl --fail --location --retry 3 "${BAR[@]}" -o "${DL}" "https://github.com/llvm/llvm-project/releases/download/${TAG}/${FILE}" \
      || die "download of ${FILE} failed"
    [[ $(sha256 "${DL}") == "${SUM}" ]] || die "${FILE} does not match llvm.lock's sha256"
    mkdir -p "${ROOT}/llvm.part"
    printf 'unpack   LLVM %s, this takes minutes\n' "${VER}" >&2
    # The one directory in the archive has the name of the file.
    tar -xf "${DL}" -C "${ROOT}/llvm.part" --strip-components=1 "${KEEP[@]/#/${FILE%.tar.xz}/}" || die "could not unpack ${FILE}"
    rm -f "${DL}"
    printf 'ok       LLVM %s downloaded and checked\n' "${VER}"
  fi
  [[ -x ${ROOT}/llvm.part/bin/clang ]] || die "the LLVM at ${ROOT}/llvm.part has no bin/clang"
  mv "${ROOT}/llvm.part" "${ROOT}/llvm"
fi

# The linker for Linux wants libxml2.so.2, which newer systems do not have. Ours is used where the system has none. doc-54.
if [[ ${HOST} == linux-* ]] && ! "${ROOT}/llvm/bin/ld.lld" --version >/dev/null 2>&1; then
  cp "${ROOT}/libexec/llvm/libxml2.so.2" "${ROOT}/llvm/lib/"
fi
"${ROOT}/llvm/bin/ld.lld" --version >/dev/null || die "the linker does not run"

for c in bin/orbis-clang prospero/bin/prospero-clang; do "${ROOT}/${c}" --version >/dev/null || die "${c} does not run"; done
printf 'ok       orbsdk %s at %s\n' "$(cat "${ROOT}/share/orbsdk/VERSION")" "${ROOT}"
printf '         start a project: %s/bin/orbis-new mygame\n' "${ROOT}"

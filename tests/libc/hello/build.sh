#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Build tests/libc/hello through orbis-clang on the FreeBSD libc sysroot, and package it. ORB-57.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   usage: tests/libc/hello/build.sh [--deploy --tag <text>] [--jemalloc-debug]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/scripts/env.sh"

TITLE_ID="ORBS00010"
DEPLOY=0; TAG=""; DEBUG_LIBC=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag) shift; TAG="${1:?--tag needs text}" ;;
    --jemalloc-debug) DEBUG_LIBC=1 ;;
    -h|--help) sed -n '5,9p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

[[ -s ${ORBSDK_SYSROOT}/usr/lib/libc.a ]] || incomplete "no libc in the sysroot; run scripts/build-libc.sh and scripts/build-sysroot.sh"
OUT="${ORBSDK_WORK}/orbsdk-libc-hello"
rm -rf "${OUT}"; mkdir -p "${OUT}"

LIBC=()
if (( DEBUG_LIBC )); then
  [[ -s ${ORBSDK_BUILD}/libc-debug/libc.a ]] || incomplete "no debug libc; run scripts/build-libc.sh --jemalloc-debug"
  LIBC=(-L"${ORBSDK_BUILD}/libc-debug")   # ahead of the sysroot's, so its libc.a wins
fi
"${ORBSDK_BIN}/orbis-clang" -O2 -Wall -Werror -std=c11 "${HERE}/hello.c" "${LIBC[@]}" -lm -lpthread -o "${OUT}/hello.elf" \
  || die "hello does not build"
"${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${OUT}/hello.elf" || die "hello breaks the crt contract"
# The TLS probe compares the loader's block with tls_probe's address, so tls_probe must start it.
"${ORBSDK_LLVM_BIN}/llvm-readelf" -sW "${OUT}/hello.elf" | awk '$4 == "TLS" && $8 == "tls_probe" && $2 + 0 == 0 { f = 1 } END { exit !f }' \
  || die "tls_probe is not at the start of the TLS image"
"${ORBSDK_BIN}/orbis-create-fself" -in="${OUT}/hello.elf" -out="${OUT}/hello.oelf" --eboot "${OUT}/eboot.bin" \
  --paid 0x3800000000000011 >/dev/null || die "create-fself failed"
pkgline="$("${ORBSDK_ROOT}/tools/make-pkg.sh" --eboot "${OUT}/eboot.bin" --out-dir "${OUT}" \
             --title-id "${TITLE_ID}" --title "orbsdk libc hello" | grep '^pkg: ')" || die "make-pkg failed"
PKG="$(sed -n 's/^pkg: \(.*\) (.*)$/\1/p' <<<"${pkgline}")"
[[ -n ${PKG} && -s ${PKG} ]] || die "make-pkg reported no usable package: ${pkgline}"
printf 'ok       %s\n' "${PKG}"

(( DEPLOY )) || { printf 'not deploying; pass --deploy --tag <text>\n'; exit 0; }
[[ -n ${TAG} ]] || die "--deploy needs --tag"
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "libchello-${TITLE_ID}-${TAG}-$(date '+%H%M')" \
  --host "${ORBSDK_CONSOLE}" || die "deploy failed"

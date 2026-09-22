#!/usr/bin/env bash
# Build orbsdk's C library, FreeBSD 11's lib/libc, with meson through orbis-clang. ORB-18.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   usage: build-libc.sh [--clean] [--jemalloc-debug]
#
# Writes build/libc/libc.a and libm.a. It compiles against the assembled sysroot's headers, so
# scripts/build-sysroot.sh runs first; the sysroot's libc.a is not replaced until the libc links a
# program (ORB-56, ORB-57).
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

CLEAN=0; DEBUG=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clean) CLEAN=1 ;;
    --jemalloc-debug) DEBUG=1 ;;
    -h|--help) sed -n '2,10p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check >/dev/null || incomplete "no pinned FreeBSD source; run scripts/fetch-freebsd.sh"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
[[ -x ${ORBSDK_BIN}/orbis-clang ]]         || incomplete "no orbis-clang; run scripts/build-sysroot.sh"
command -v meson >/dev/null                || incomplete "meson is not installed"
command -v ninja >/dev/null                || incomplete "ninja is not installed"

OUT="${ORBSDK_BUILD}/libc"
MESON=(-Dfreebsd="${ORBSDK_FREEBSD}")
if (( DEBUG )); then
  # A second archive, with jemalloc's assertions, for bring-up on the console (ORB-57).
  OUT="${ORBSDK_BUILD}/libc-debug"; MESON+=(-Djemalloc_debug=true)
fi
(( CLEAN )) && rm -rf "${OUT}"
if [[ ! -f ${OUT}/build.ninja ]]; then
  meson setup "${OUT}" "${ORBSDK_ROOT}/runtime/libc" --cross-file "${ORBSDK_BIN}/orbis.ini" \
    "${MESON[@]}" >/dev/null || die "meson setup failed; see ${OUT}/meson-logs"
fi
ninja -C "${OUT}" >"${OUT}/ninja.log" 2>&1 || { tail -40 "${OUT}/ninja.log" >&2; die "the libc does not build; the whole log is ${OUT}/ninja.log"; }
[[ -s ${OUT}/libc.a ]] || die "no libc.a in ${OUT}"

for a in libc.a libm.a; do
  bash "${ORBSDK_ROOT}/runtime/libc/check-archive.sh" "${OUT}/${a}" || die "${a} bypasses libkernel"
done
printf 'ok       %s: %s objects\n' "${OUT}/libc.a" "$("${ORBSDK_LLVM_BIN}/llvm-ar" t "${OUT}/libc.a" | wc -l | tr -d ' ')"

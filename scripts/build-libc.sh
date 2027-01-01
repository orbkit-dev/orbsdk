#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the C library, FreeBSD 11's lib/libc over libkernel, and put it into the sysroot. The second step of build-sdk.sh.
# doc-20, doc-21.
#
#   scripts/build-libc.sh [--clean] [--jemalloc-debug]
#
#   --jemalloc-debug   build/libc-debug instead, with jemalloc's assertions and not in the sysroot
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

CLEAN=0; DEBUG=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clean) CLEAN=1 ;;
    --jemalloc-debug) DEBUG=1 ;;
    -h|--help) orbsdk_usage "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check >/dev/null || incomplete "no pinned FreeBSD source; run scripts/fetch-freebsd.sh"
[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang && -f ${ORBSDK_SYSROOT}/usr/lib/crt1.o ]] || incomplete "no sysroot to build on; run scripts/build-sdk.sh"
command -v meson >/dev/null                || incomplete "meson is not installed"
command -v ninja >/dev/null                || incomplete "ninja is not installed"

OUT="${ORBSDK_BUILD}/libc"
MESON=(-Dfreebsd="${ORBSDK_FREEBSD}")
if (( DEBUG )); then
  OUT="${ORBSDK_BUILD}/libc-debug"; MESON+=(-Djemalloc_debug=true)
fi
(( ! CLEAN )) || rm -rf "${OUT:?}"
# The build directory remembers the sources and the compiler, and reads the list of patches only when it is configured.
WANT_SOURCES="$(cat "${ORBSDK_ROOT}/freebsd.lock" "${ORBSDK_ROOT}/llvm.lock")"
if [[ -d ${OUT} && $(cat "${OUT}/.orbsdk-sources" 2>/dev/null) != "${WANT_SOURCES}" ]]; then
  printf 'sources  the FreeBSD or LLVM pin changed; removing %s\n' "${OUT}"
  rm -rf "${OUT:?}"
fi
patch_stamp() { cat "${ORBSDK_ROOT}"/runtime/libc/patches/*.patch | git hash-object --stdin; }
WANT_PATCHES="$(patch_stamp)"
if [[ -f ${OUT}/build.ninja && $(cat "${OUT}/.orbsdk-patches" 2>/dev/null) != "${WANT_PATCHES}" ]]; then
  printf 'patches  changed; reconfiguring %s\n' "${OUT}"
  meson setup --reconfigure "${OUT}" "${ORBSDK_ROOT}/runtime/libc" --cross-file "${ORBSDK_BIN}/${ORBSDK_TARGET}.ini" \
    "${MESON[@]}" >/dev/null || die "meson reconfigure failed; see ${OUT}/meson-logs"
fi
if [[ ! -f ${OUT}/build.ninja ]]; then
  meson setup "${OUT}" "${ORBSDK_ROOT}/runtime/libc" --cross-file "${ORBSDK_BIN}/${ORBSDK_TARGET}.ini" \
    "${MESON[@]}" >/dev/null || die "meson setup failed; see ${OUT}/meson-logs"
fi
printf '%s\n' "${WANT_PATCHES}" > "${OUT}/.orbsdk-patches"
printf '%s\n' "${WANT_SOURCES}" > "${OUT}/.orbsdk-sources"
ninja -C "${OUT}" >"${OUT}/ninja.log" 2>&1 || { tail -40 "${OUT}/ninja.log" >&2; die "the libc does not build; the whole log is ${OUT}/ninja.log"; }
[[ -s ${OUT}/libc.a ]] || die "no libc.a in ${OUT}"

for a in libc.a libm.a libstdthreads.a; do
  bash "${ORBSDK_ROOT}/runtime/libc/check-archive.sh" "${OUT}/${a}" || die "${a} bypasses libkernel"
done
# Meson names an object after the whole path of its source. The sysroot's copy has only the part inside FreeBSD.
install_archive() { # install_archive <archive>
  local d="${OUT}/members" ar="${ORBSDK_LLVM_BIN}/llvm-ar" to m n names=()
  to="${ORBSDK_SYSROOT}/usr/lib/$(basename "$1")"
  rm -rf "${d:?}" "${to:?}"; mkdir -p "${d}"
  (cd "${d}" && "${ar}" x "$1") || return 1
  while read -r m; do
    n="${m##*freebsd-"${ORBSDK_FREEBSD_COMMIT}"_}"
    [[ ! ${n} =~ ^[0-9a-f]{40}_(.*) ]] || n="${BASH_REMATCH[1]}"   # a hash of the path, where the name was too long
    [[ ${n} == "${m}" ]] || { [[ ! -e ${d}/${n} ]] && mv "${d}/${m}" "${d}/${n}"; } || return 1
    names+=("${n}")
  done < <("${ar}" t "$1")
  [[ $(find "${d}" -type f | wc -l) -eq ${#names[@]} ]] || return 1   # two members of one name
  (cd "${d}" && "${ar}" rcsD "${to}" "${names[@]}") || return 1
  rm -rf "${d:?}"
}
if (( ! DEBUG )); then
  for a in libc.a libm.a libstdthreads.a; do install_archive "${OUT}/${a}" || die "${a} could not be copied to the sysroot"; done
  LICENCES="${ORBSDK_SYSROOT}/usr/share/licenses/FreeBSD"
  mkdir -p "${LICENCES}"
  cp "${ORBSDK_FREEBSD}/contrib/jemalloc/COPYING" "${LICENCES}/COPYING-jemalloc"
  python3 "${ORBSDK_ROOT}/scripts/notices.py" "${OUT}" "build=${OUT}" "nss=${ORBSDK_ROOT}/runtime/libc/nss" "freebsd=${ORBSDK_FREEBSD}" > "${LICENCES}/NOTICES" \
    || die "no notices of the C library"
fi
printf 'ok       %s: %s objects\n' "${OUT}/libc.a" "$("${ORBSDK_LLVM_BIN}/llvm-ar" t "${OUT}/libc.a" | wc -l | tr -d ' ')"

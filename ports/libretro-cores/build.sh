#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build libretro cores for the console that ORBSDK_TARGET names, each with its own makefile. cores/<name> has a core's
# source and options, patches/<name>/ its patches.
#
#   ports/libretro-cores/build.sh [--jobs N] [--force] [core]...        all cores when none is named
#
# A core is built again when its own files here or the line in SDK changed, and not when the SDK did (doc-43).
# Exit codes: 0 ok · 1 a core failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

HERE="${ORBSDK_ROOT}/ports/libretro-cores"; T="${ORBSDK_TARGET}"; WORK="${ORBSDK_WORK}/libretro-cores-${T}"
JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"; FORCE=0; CORES=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --jobs)  shift; JOBS="${1:?--jobs needs a number}" ;;
    --force) FORCE=1 ;;
    -*) sed -n '8p' "$0" >&2; exit 2 ;;
    *) [[ -f ${HERE}/cores/$1 ]] || { printf 'no core %s in %s\n' "$1" "${HERE}/cores" >&2; exit 2; }; CORES+=("$1") ;;
  esac
  shift
done
[[ ${#CORES[@]} -gt 0 ]] || for f in "${HERE}"/cores/*; do CORES+=("$(basename "${f}")"); done
[[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || { printf 'INCOMPLETE  no sysroot; run scripts/build-sdk.sh\n' >&2; exit 4; }
mkdir -p "${WORK}/out"

# The flags are in CC, because a core's makefile sets CFLAGS itself. Upstream has code for another SDK under ORBIS.
FLAGS="-isystem ${ORBSDK_PORTLIBS}/include -L${ORBSDK_PORTLIBS}/lib -Wno-unused-command-line-argument"; [[ ${T} == prospero ]] || FLAGS="-U__ORBIS__ -UORBIS ${FLAGS}"

build() ( # build <core>, in a shell of its own
  set -e
  core="$1"; W="${WORK}/${core}"; out="${WORK}/out/${core}_libretro.prx"
  get() { sed -n "s/^$1:[[:space:]]*//p" "${HERE}/cores/${core}"; }
  key="$( (cd "${HERE}" && for f in SDK "cores/${core}" $(find "patches/${core}" -type f 2>/dev/null | LC_ALL=C sort); do
    printf '%s ' "${f}"; sed '/^licence:/d' "${f}" | git hash-object --stdin; done) | git hash-object --stdin)"
  if (( ! FORCE )) && [[ -s ${out} && $(cat "${W}.key" 2>/dev/null) == "${key}" ]]; then printf 'current  %s\n' "${core}"; exit 0; fi

  rm -rf "${W:?}" "${W}.key" "${out}"; mkdir -p "${W}"
  fail() { printf 'FAILED   %s: %s; see %s\n' "${core}" "$1" "${W}"; exit 1; }
  { git -C "${W}" init -q src && git -C "${W}/src" fetch -q --depth 1 "$(get upstream)" "$(get ref)" \
      && git -C "${W}/src" -c advice.detachedHead=false checkout -q FETCH_HEAD; } > "${W}/fetch.log" 2>&1 || fail "its source cannot be fetched"
  [[ -z $(get submodules) ]] || git -C "${W}/src" submodule update -q --init --recursive --depth 1 >> "${W}/fetch.log" 2>&1 || fail "its submodules cannot be fetched"
  [[ ! -d ${HERE}/patches/${core} ]] \
    || "${ORBSDK_ROOT}/tools/orbis-patch.sh" apply "libretro-cores/${core}" "${W}/src" > "${W}/patch.log" 2>&1 || fail "a patch does not apply"
  dir="$(get dir)"; makefile="$(get makefile)"; flags="${FLAGS} $(get flags)"; ar="$(get ar)"; read -ra options <<<"$(get options)"
  make -C "${W}/src/${dir:-.}" -f "${makefile:-Makefile}" -j"${JOBS}" platform=unix "CC=${ORBSDK_BIN}/${T}-clang ${flags}" \
    "CXX=${ORBSDK_BIN}/${T}-clang++ ${flags}" "AR=${ORBSDK_BIN}/${T}-ar${ar:+ ${ar}}" "RANLIB=${ORBSDK_BIN}/${T}-ranlib" ${options[@]+"${options[@]}"} > "${W}/make.log" 2>&1 \
    || fail "make failed"
  elf="${W}/src/${dir:-.}/${core}_libretro.so"; [[ -s ${elf} ]] || fail "make left no ${core}_libretro.so"
  bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" module "${elf}" > "${W}/check.log" 2>&1 || fail "it is not a good module"
  "${ORBSDK_BIN}/${T}-elf" build "${elf}" --oelf "${W}/core.oelf" --prx "${out}" --module-name "${core}_libretro" > "${W}/elf.log" 2>&1 \
    || fail "it cannot be converted"
  printf '%s\n' "${key}" > "${W}.key"
  printf 'ok       %s (%s)\n' "${out}" "$(du -h "${out}" | cut -f1 | tr -d ' ')"
)

failed=0
for core in "${CORES[@]}"; do build "${core}" || failed=1; done
exit "${failed}"

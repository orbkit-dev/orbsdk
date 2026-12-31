#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build RetroArch's libretro cores on orbsdk with the fork's ps4/build-cores.sh. ORB-42.3.3.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/retroarch/cores.sh [--gl es] [--deploy] [--all | <core>...] [-- <build-cores.sh options>]
#
# Each core links with orbis-clang -shared. The set lands in ~/.cache/ps4-cores/out-orbsdk (out-orbsdk-es),
# beside the ps4-support build's out/. --deploy puts the named cores' .prx in /data/retroarch/cores,
# which both frontends read: the ps4-support frontend walks a core's .init_array itself and would run
# an orbsdk core's constructors twice, so load them from the orbsdk frontend.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

DEPLOY=0; GL=desktop; ARGS=(); CORES=(); ALL=0
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --gl) shift; GL="${1:?--gl needs es or desktop}" ;;
    --all) ALL=1 ;;
    --) shift; ARGS+=("$@"); break ;;
    -h|--help) sed -n '6p' "$0" >&2; exit 2 ;;
    -*) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
    *) CORES+=("$1") ;;
  esac
  shift
done
(( ALL || ${#CORES[@]} )) || { sed -n '6p' "$0" >&2; exit 2; }

SRC="${ORBSDK_RETROARCH}"
RECIPE="${SRC}/.libretro-super/recipes/linux/cores-linux-x64-generic"
grep -q 'orbis-clang' "${SRC}/ps4/build-cores.sh" 2>/dev/null \
  || incomplete "${SRC} is not on its orbsdk branch (git -C ${SRC} switch orbsdk)"
[[ -f ${RECIPE} ]] || incomplete "no libretro-super recipe at ${RECIPE} (git clone https://github.com/libretro/libretro-super ${SRC}/.libretro-super)"
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check orbis-mesa >/dev/null \
  || incomplete "no current orbis-mesa portlib; run tools/orbis-portlib.sh build orbis-mesa"

OUT="${HOME}/.cache/ps4-cores/out-orbsdk"; [[ ${GL} == es ]] && OUT+="-es"
SEL=("${CORES[@]}"); (( ALL )) && SEL=(--all)
ORBSDK_ROOT="${ORBSDK_ROOT}" bash "${SRC}/ps4/build-cores.sh" --recipe "${RECIPE}" --gl "${GL}" --out "${OUT}" \
  ${ARGS[@]+"${ARGS[@]}"} "${SEL[@]}"

(( DEPLOY )) || exit 0
(( ${#CORES[@]} )) || { printf 'FAILED  --deploy takes named cores, not --all\n' >&2; exit 1; }
ALSO=()
for c in "${CORES[@]}"; do
  f="${OUT}/${c}_libretro.prx"
  [[ -s ${f} ]] || { printf 'FAILED  no %s\n' "${f}" >&2; exit 1; }
  ALSO+=(--also "${f}:/data/retroarch/cores/${c}_libretro.prx")
done
"${ORBSDK_ROOT}/tools/deploy.sh" --host "${ORBSDK_CONSOLE}" "${ALSO[@]}"

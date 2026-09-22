#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# Rebuild nids/ from ps4libdoc's names and the exports of a console's system modules. ORB-12; see
# doc-18.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tools/orbis-nids-bootstrap.sh [--host <ip>] [--no-fetch] [--firmware <x.yy>]
#
#   --no-fetch   reuse the modules and ps4libdoc already under ${ORBSDK_WORK}/orbsdk-nids
#   --firmware   the console's firmware, when the SDK version libkernel carries does not say it
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

# ps4libdoc: the doc branch (known_names.txt) and the newest firmware branch, pinned.
PS4LIBDOC_URL="https://github.com/idc/ps4libdoc.git"
PS4LIBDOC_DOC="8bff4863ac2f788149bbbf13a7eddc1222aec08b"
PS4LIBDOC_900="a71315e7f36e312ae71e9e3a92982e9ffbfc725f"

HOST="${ORBSDK_CONSOLE}"; PORT="${ORBIS_FTP_PORT:-2121}"; FETCH=1; FIRMWARE=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) shift; HOST="${1:?}" ;;
    --no-fetch) FETCH=0 ;;
    --firmware) shift; FIRMWARE=(--firmware "${1:?}") ;;
    -h|--help) sed -n '10,13p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

[[ -x ${ORBSDK_BIN}/orbis-clang ]] || incomplete "no orbis-clang; run scripts/build-sysroot.sh"
W="${ORBSDK_WORK}/orbsdk-nids"
DOC="${W}/ps4libdoc"; MODS="${W}/console"
mkdir -p "${W}"

if (( FETCH )); then
  command -v lftp >/dev/null || incomplete "lftp is required"
  if [[ ! -d ${DOC}/.git ]]; then git clone -q "${PS4LIBDOC_URL}" "${DOC}" || die "cannot clone ${PS4LIBDOC_URL}"; fi
  git -C "${DOC}" fetch -q origin doc 9.00 || die "cannot fetch ps4libdoc"
  git -C "${DOC}" checkout -q "${PS4LIBDOC_DOC}" || die "ps4libdoc has no ${PS4LIBDOC_DOC}"
  rm -rf "${W}/ps4libdoc-9.00"; mkdir -p "${W}/ps4libdoc-9.00"
  git -C "${DOC}" archive "${PS4LIBDOC_900}" | tar -x -C "${W}/ps4libdoc-9.00" || die "ps4libdoc has no ${PS4LIBDOC_900}"

  # GoldHEN's FTP decrypts a SELF on the way out, so a module arrives as a plain ELF.
  L="set net:max-retries 2; set net:timeout 20; set xfer:clobber on"
  list="$(lftp -p "${PORT}" "${HOST}" -e "${L}; cls -l /system/common/lib/; bye" 2>&1)" \
    || die "the console at ${HOST}:${PORT} does not answer: ${list}"
  rm -rf "${MODS}"; mkdir -p "${MODS}/system/common/lib"
  grep -oE '/system/common/lib/[^ ]+\.sprx$' <<<"${list}" \
    | sed "s|.*|get \"&\" -o \"${MODS}/system/common/lib/\"|" > "${W}/get.lftp"
  [[ -s ${W}/get.lftp ]] || die "no .sprx in the console's /system/common/lib"
  lftp -p "${PORT}" "${HOST}" -e "${L}; source ${W}/get.lftp; bye" >"${W}/get.log" 2>&1 || die "download failed; see ${W}/get.log"
fi
[[ -f ${DOC}/known_names.txt && -d ${MODS}/system/common/lib ]] || incomplete "nothing fetched under ${W}; run without --no-fetch"

CONSUMERS=()
for r in "${ORBSDK_RETROARCH}" "${ORBSDK_OPENGOTHIC}" "${ORBSDK_OPENGOTHIC}/lib/Tempest" "${ORBSDK_SONIC3AIR}" \
         "${ORBSDK_SDL2_SRC}" "${ORBSDK_MESA_SRC}" "${ORBSDK_VKGLCTS}"; do
  [[ -d ${r} ]] && CONSUMERS+=(--consumer "${r}")
done
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" bootstrap --console "${MODS}" \
  --ps4libdoc "${DOC}" --ps4libdoc-json "${W}/ps4libdoc-9.00" \
  --clang "${ORBSDK_BIN}/orbis-clang" --include "${ORBSDK_SYSROOT}/usr/include" "${CONSUMERS[@]}" "${FIRMWARE[@]}" \
  --source "ps4libdoc doc@${PS4LIBDOC_DOC:0:7} and 9.00@${PS4LIBDOC_900:0:7}; modules from ${HOST} over FTP on $(date '+%Y-%m-%d')" \
  --out "${ORBSDK_ROOT}/nids" || die "bootstrap failed"

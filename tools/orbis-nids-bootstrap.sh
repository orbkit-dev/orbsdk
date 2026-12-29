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
#
#   ORBSDK_TARGET=prospero tools/orbis-nids-bootstrap.sh --dump <dir> --firmware <x.yy> [--no-fetch]
#
#   rebuilds nids/prospero from a directory that holds system/common/lib and system_ex/common_ex/lib of a
#   PS5, decrypted. Names come from the pinned orbabi first, then from ps4libdoc; decision-34, doc-30
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

# ps4libdoc: the doc branch (known_names.txt) and the newest firmware branch, pinned.
PS4LIBDOC_URL="https://github.com/idc/ps4libdoc.git"
PS4LIBDOC_DOC="8bff4863ac2f788149bbbf13a7eddc1222aec08b"
PS4LIBDOC_900="a71315e7f36e312ae71e9e3a92982e9ffbfc725f"

HOST="${ORBSDK_CONSOLE}"; PORT="${ORBIS_FTP_PORT:-2121}"; FETCH=1; FIRMWARE=(); DUMP=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) shift; HOST="${1:?}" ;;
    --no-fetch) FETCH=0 ;;
    --firmware) shift; FIRMWARE=(--firmware "${1:?}") ;;
    --dump) shift; DUMP="${1:?}" ;;
    -h|--help) sed -n '10,18p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

[[ -x ${ORBSDK_BIN}/${ORBSDK_TARGET}-clang ]] || incomplete "no ${ORBSDK_TARGET}-clang; run scripts/build-sysroot.sh"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  [[ -n ${DUMP} && ${#FIRMWARE[@]} -gt 0 ]] || { sed -n '15,18p' "$0" >&2; exit 2; }
  [[ -d ${DUMP}/system/common/lib && -d ${DUMP}/system_ex/common_ex/lib ]] || incomplete "no PS5 modules in ${DUMP}"
else
  [[ -z ${DUMP} ]] || { sed -n '10,18p' "$0" >&2; exit 2; }
fi
bash "${ORBSDK_ROOT}/scripts/fetch-orbabi.sh" >/dev/null || incomplete "no pinned orbabi"
ORBABI="${ORBSDK_ORBABI}/include/${ORBSDK_TARGET}"
W="${ORBSDK_WORK}/orbsdk-nids"
DOC="${W}/ps4libdoc"; MODS="${W}/console"
mkdir -p "${W}"

if (( FETCH )); then
  if [[ ! -d ${DOC}/.git ]]; then git clone -q "${PS4LIBDOC_URL}" "${DOC}" || die "cannot clone ${PS4LIBDOC_URL}"; fi
  git -C "${DOC}" fetch -q origin doc 9.00 || die "cannot fetch ps4libdoc"
  git -C "${DOC}" checkout -q "${PS4LIBDOC_DOC}" || die "ps4libdoc has no ${PS4LIBDOC_DOC}"
  rm -rf "${W}/ps4libdoc-9.00"; mkdir -p "${W}/ps4libdoc-9.00"
  git -C "${DOC}" archive "${PS4LIBDOC_900}" | tar -x -C "${W}/ps4libdoc-9.00" || die "ps4libdoc has no ${PS4LIBDOC_900}"

  if [[ ${ORBSDK_TARGET} == orbis ]]; then
  command -v lftp >/dev/null || incomplete "lftp is required"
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
fi
[[ ${ORBSDK_TARGET} == orbis ]] || MODS="${DUMP}"
[[ -f ${DOC}/known_names.txt && -d ${MODS}/system/common/lib ]] || incomplete "nothing fetched under ${W}; run without --no-fetch"

if [[ ${ORBSDK_TARGET} == prospero ]]; then
  # No argument counts from the ports' sources: what they declare was written for the PS4.
  python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" bootstrap --console "${MODS}" \
    --ps4libdoc "${DOC}" --ps4libdoc-json "${W}/ps4libdoc-9.00" --orbabi "${ORBABI}" \
    --clang "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" --include "${ORBSDK_SYSROOT}/usr/include" "${FIRMWARE[@]}" \
    --source "ps4libdoc doc@${PS4LIBDOC_DOC:0:7} and 9.00@${PS4LIBDOC_900:0:7}; orbabi@${ORBSDK_ORBABI_COMMIT:0:7}; modules from a decrypted firmware ${FIRMWARE[1]}" \
    --out "${ORBSDK_ROOT}/nids/prospero" || die "bootstrap failed"
  exit 0
fi
CONSUMERS=()
for r in "${ORBSDK_RETROARCH}" "${ORBSDK_OPENGOTHIC}" "${ORBSDK_OPENGOTHIC}/lib/Tempest" "${ORBSDK_SONIC3AIR}" \
         "${ORBSDK_SDL2_SRC}" "${ORBSDK_MESA_SRC}" "${ORBSDK_VKGLCTS}"; do
  [[ -d ${r} ]] && CONSUMERS+=(--consumer "${r}")
done
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" bootstrap --console "${MODS}" \
  --ps4libdoc "${DOC}" --ps4libdoc-json "${W}/ps4libdoc-9.00" --orbabi "${ORBABI}" \
  --clang "${ORBSDK_BIN}/orbis-clang" --include "${ORBSDK_SYSROOT}/usr/include" "${CONSUMERS[@]}" "${FIRMWARE[@]}" \
  --source "ps4libdoc doc@${PS4LIBDOC_DOC:0:7} and 9.00@${PS4LIBDOC_900:0:7}; orbabi@${ORBSDK_ORBABI_COMMIT:0:7}; modules from a console over FTP" \
  --out "${ORBSDK_ROOT}/nids" || die "bootstrap failed"

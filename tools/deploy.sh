#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Put a .pkg, or a PlayStation 5 title's folder, on the console over FTP and verify each size from the console's
# listing. See doc-4, doc-12 and doc-29. (Only --also files small enough to compare are read back.)
#
#   tools/deploy.sh --pkg <file> --name <short> [--host <ip>] [--also <file>:<remote>]...
#   tools/deploy.sh --app <folder> [--host <ip>]
#
#   --pkg    the package; it lands at /data/pkg/<name>-YYYYMMDD.pkg, the only place the console installs from
#   --app    the folder that make-pkg.sh made, named by its title id; it lands in /data/homebrew. Files that are only
#            on the console stay there
#   --name   what the package is; name the build exactly (<what>-<title>-<tag>-<HHMM>)
#   --also   an extra file, as <local>:<remote>; verified byte for byte when under 1 MiB AND not a
#            SELF, by size otherwise - GoldHEN's FTP decrypts a SELF on the way back (see below)
#   --host   console address (default: ORBIS_CONSOLE)
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

# GNU stat, then BSD stat.
orbis_size() { stat -Lc%s "$1" 2>/dev/null || stat -Lf%z "$1"; }

PKG=""; APP=""; NAME=""; HOST="${ORBSDK_CONSOLE}"; PORT="${ORBIS_FTP_PORT:-2121}"
ALSO=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pkg)  PKG="$2"; shift 2 ;;
    --app)  APP="${2%/}"; shift 2 ;;
    --name) NAME="$2"; shift 2 ;;
    --host) HOST="$2"; shift 2 ;;
    --also) ALSO+=("$2"); shift 2 ;;
    -h|--help) orbsdk_usage "$0"; exit 0 ;;
    *) echo "!! unknown argument: $1" >&2; exit 1 ;;
  esac
done

die() { echo "!! $*" >&2; exit 1; }
command -v lftp >/dev/null || die "lftp is required"
[[ -n "${HOST}" ]] || die "no console: give --host <ip> or set ORBIS_CONSOLE"

REMOTE=""
if [[ -n "${PKG}" ]]; then
  [[ -f "${PKG}" ]] || die "no such package: ${PKG}"
  [[ -n "${NAME}" ]] || die "--name is required with --pkg, so the console file says what it is"
  REMOTE="/data/pkg/${NAME}-$(date '+%Y%m%d').pkg"
fi

# Every lftp call checks its status and prints lftp's output on failure; the settings stop lftp
# retrying a console that is off forever.
LFTP_SETTINGS="set net:max-retries 2; set net:timeout 10; set net:reconnect-interval-base 4; set xfer:timeout 60"

lftp_do() {
  local script="$1" out status
  out="$(lftp -p "${PORT}" "${HOST}" -e "${LFTP_SETTINGS}; ${script}; bye" 2>&1)" && status=0 || status=$?
  if [[ ${status} -ne 0 ]]; then
    echo "!! lftp failed (status ${status}) running: ${script}" >&2
    [[ -n "${out}" ]] && echo "${out}" >&2
    exit 1
  fi
  printf '%s' "${out}"
}

put() {
  local local_f="$1" remote_f="$2"
  echo "== $(orbis_size "${local_f}") B  ${local_f}"
  echo "   -> ${remote_f}"
  lftp_do "mkdir -p -f \"$(dirname "${remote_f}")\"; put \"${local_f}\" -o \"${remote_f}\"" >/dev/null
}

# The consoles' FTP servers answer only `cls -l <directory>`. Before the name, which may have spaces, are the size, the
# month, the day and the time; what is before the size is different on each console.
remote_size() {
  local remote_f="$1" v
  v="$(lftp_do "cls -l \"$(dirname "${remote_f}")/\"" | awk -v n=" ${remote_f}" \
    'length($0) > length(n) && substr($0, length($0) - length(n) + 1) == n { $0 = substr($0, 1, length($0) - length(n)); print $(NF - 3); exit }')"
  [[ "${v}" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "${v}"
}

verify_size() {
  local local_f="$1" remote_f="$2" want got
  want="$(orbis_size "${local_f}")"
  got="$(remote_size "${remote_f}")" || die \
    "could not read a size for ${remote_f} from the console - it is missing, or the listing format changed"
  [[ -n "${got}" ]] || die "${remote_f} is not on the console after the upload"
  [[ "${want}" == "${got}" ]] || die "${remote_f} is ${got} bytes on the console, sent ${want}"
  echo "   verified: ${got} B on the console"
}

verify_bytes() {
  local local_f="$1" remote_f="$2" dir
  # A directory: lftp get -o will not overwrite an existing file.
  dir="$(mktemp -d)"
  lftp_do "get \"${remote_f}\" -o \"${dir}/f\"" >/dev/null
  if ! cmp -s "${local_f}" "${dir}/f"; then
    rm -rf "${dir}"
    die "read-back of ${remote_f} differs from what was sent"
  fi
  rm -rf "${dir}"
  echo "   verified: identical byte for byte"
}

if [[ -n "${APP}" ]]; then
  [[ -z "${PKG}" ]] || die "--pkg is for one console and --app for the other"
  TITLE_ID="$(basename "${APP}")"
  [[ "${TITLE_ID}" =~ ^[A-Z]{4}[0-9]{5}$ && -f "${APP}/sce_sys/param.json" ]] || die "${APP} is not a title's folder"
  while IFS= read -r f; do
    put "${APP}/${f}" "/data/homebrew/${TITLE_ID}/${f}"
    verify_size "${APP}/${f}" "/data/homebrew/${TITLE_ID}/${f}"
  done < <(cd "${APP}" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
  echo
  echo "== RUN: start ${TITLE_ID} from the home screen. A new title needs ShadowMountPlus to be running (doc-29)."
fi

for spec in ${ALSO[@]+"${ALSO[@]}"}; do
  l="${spec%%:*}"; r="${spec#*:}"
  [[ -f "$l" ]] || die "no such file: $l"
  put "$l" "$r"
  # GoldHEN's FTP decrypts a SELF (.prx, eboot.bin) on the way back, so only its size can be compared.
  if [[ "$(orbis_size "$l")" -lt 1048576 && "$(head -c4 "$l" | od -An -tx1 | tr -d ' ')" != 4f153d1d ]]; then
    verify_bytes "$l" "$r"
  else
    verify_size "$l" "$r"
  fi
done

if [[ -n "${PKG}" ]]; then
  put "${PKG}" "${REMOTE}"
  verify_size "${PKG}" "${REMOTE}"
  echo
  echo "== INSTALL + RUN"
  echo "   Install ${REMOTE} on the console, then start it."
  echo "   ⚠ An older package under the same title id is already installed; without installing"
  echo "     this one the run uses the old binary and ignores everything built above."
elif [[ -n "${APP}" ]]; then
  :
elif [[ ${#ALSO[@]} -gt 0 ]]; then
  echo
  echo "== RUN, no install"
  echo "   Only configuration changed; the installed package is unaffected."
else
  die "nothing to do - pass --pkg, --app or --also"
fi

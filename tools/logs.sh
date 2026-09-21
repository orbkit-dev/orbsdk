#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Get the console's logs. See doc-4 and doc-12.
#
#   tools/logs.sh klog          GoldHEN's klog over TCP 3232: stdout, and the lines from before main
#   tools/logs.sh [<name>]      the /data/*.log files a title wrote, over FTP; <name> filters by basename
#
# Output goes to build/ps4-logs/. PS4_KLOG_PORT, PS4_LOG_MATCH and PS4_LOG_DIR override the defaults.
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

# An unknown first word is a name filter, not an error.
MODE="fetch"
FILTER=""
case "${1:-}" in
"") ;;
fetch | get | ftp)
  MODE="fetch"
  FILTER="${2:-}"
  ;;
klog | tcp) MODE="klog" ;;
-h | --help)
  sed -n '5,10p' "$0"
  exit 0
  ;;
*) FILTER="$1" ;;
esac


PS4_IP="${ORBSDK_CONSOLE}"
PS4_FTP_PORT="${ORBIS_FTP_PORT:-2121}"
PS4_KLOG_PORT="${PS4_KLOG_PORT:-3232}"
PS4_LOG_MATCH="${PS4_LOG_MATCH:-\.log(\.[0-9]+)?$}"
PS4_LOG_DIR="${PS4_LOG_DIR:-${ORBSDK_BUILD}/ps4-logs}"

mkdir -p "$PS4_LOG_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"

die() {
  echo "!! $*" >&2
  exit 1
}

# ---------------------------------------------------------------- klog, the fallback
if [[ "$MODE" == "klog" ]]; then
  command -v python3 >/dev/null || die "python3 is required for klog mode"
  OUT="${PS4_LOG_DIR}/ps4-klog-${STAMP}.log"
  echo "logs: klog ${PS4_IP}:${PS4_KLOG_PORT} -> ${OUT}"
  # The stream is not line-aligned, so it is split here; the timestamps are the host's (doc-4).
  exec python3 -c '
import datetime, socket, sys

host, port, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]

def stamp():
    return datetime.datetime.now().strftime("%H:%M:%S.%f")[:-3]

fh = open(out, "a", encoding="utf-8", buffering=1)

def emit(line):
    text = stamp() + " " + line.rstrip()
    print(text, flush=True)
    fh.write(text + "\n")

buf = ""
try:
    with socket.create_connection((host, port), timeout=10) as sock:
        sock.settimeout(None)
        emit("[klog] connected (ctrl-c to stop)")
        while True:
            chunk = sock.recv(4096)
            if not chunk:
                emit("[klog] closed by console")
                break
            buf += chunk.decode("utf-8", "replace")
            while "\n" in buf:
                line, buf = buf.split("\n", 1)
                emit(line)
except KeyboardInterrupt:
    pass
except OSError as err:
    emit("[klog] " + str(err))
    sys.exit(1)
if buf:
    emit(buf)
emit("[klog] stopped")
' "$PS4_IP" "$PS4_KLOG_PORT" "$OUT"
fi

# ---------------------------------------------------------------- fetch, the primary
command -v lftp >/dev/null || die "lftp is required (the same dependency deploy.sh already has)"

# The same lftp bounds as tools/deploy.sh.
LFTP_SETTINGS="set net:max-retries 2; set net:timeout 10; set net:reconnect-interval-base 4; set xfer:timeout 60"

lftp_do() {
  local script="$1" out status
  out="$(lftp -p "${PS4_FTP_PORT}" "${PS4_IP}" -e "${LFTP_SETTINGS}; ${script}; bye" 2>&1)" && status=0 || status=$?
  if [[ ${status} -ne 0 ]]; then
    echo "!! lftp failed (status ${status}) running: ${script}" >&2
    [[ -n "${out}" ]] && echo "${out}" >&2
    exit 1
  fi
  printf '%s' "${out}"
}

OUT_DIR="${PS4_LOG_DIR}/ps4-${STAMP}"
echo "logs: ${PS4_IP}:${PS4_FTP_PORT} /data -> ${OUT_DIR}"

# This FTP server answers only `cls -l <directory>`; names are picked out of the listing by $NF.
LISTING="$(lftp_do 'cls -l "/data/"')"
REMOTE=()
while IFS= read -r line; do
  [[ -n "$line" ]] && REMOTE+=("$line")
done < <(printf '%s\n' "$LISTING" |
  awk -v re="$PS4_LOG_MATCH" -v f="$FILTER" '
    $NF ~ re {
      name = $NF
      sub(/^.*\//, "", name)
      # index(), not a regex: a title name is a fixed string and a caller who types one is not
      # writing a pattern. `mednafen_psx` would otherwise match nothing, because it contains no
      # metacharacter that would help and one, `_`, that reads as a literal anyway.
      if (f == "" || index(name, f) > 0) print $NF
    }')

if [[ ${#REMOTE[@]} -eq 0 ]]; then
  if [[ -n "$FILTER" ]]; then
    echo "logs: nothing in /data matches ${PS4_LOG_MATCH} and contains '${FILTER}'"
    echo "      Run it with no filter to see what IS there."
  else
    echo "logs: nothing in /data matches ${PS4_LOG_MATCH}"
  fi
  echo "      Either the title never reached the point where it opens its log, or it never"
  echo "      started. That is the question \`$0 klog\` answers: klog carries the lines from"
  echo "      before our code runs and from a process that died before it wrote anything."
  exit 1
fi

mkdir -p "$OUT_DIR"
for r in "${REMOTE[@]}"; do
  b="$(basename "$r")"
  lftp_do "get \"${r}\" -o \"${OUT_DIR}/${b}\"" >/dev/null
  # ⚠ THE SIZE IS READ FROM THE FETCHED FILE, NOT FROM lftp's EXIT STATUS. Every artefact check in
  # this project that trusted a status code has eventually reported success over a failure, and a
  # zero-byte log that arrived cleanly is still a log with nothing in it. Portable: macOS stat has
  # no -c (`stat: illegal option -- c`) and writes that to stderr while the substitution yields the
  # empty string, so the GNU form is tried first and the BSD form second.
  n="$(stat -c%s "${OUT_DIR}/${b}" 2>/dev/null || stat -f%z "${OUT_DIR}/${b}")"
  printf '  %10s B  %s\n' "$n" "$b"
  [[ "$n" -gt 0 ]] || echo "             ^ empty - the title opened it and wrote nothing"
done

echo "logs: ${#REMOTE[@]} file(s) in ${OUT_DIR}"
echo "      \`$0 klog\` is the fallback for a run that died before it wrote any of this."

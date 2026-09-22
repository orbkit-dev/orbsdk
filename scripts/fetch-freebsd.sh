#!/usr/bin/env bash
# Fetch the pinned FreeBSD source: a sparse checkout of the commit in freebsd.lock. ORB-18.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   usage: fetch-freebsd.sh [--check] [--print-root]
#
#   --check        verify the checkout that is already there; download nothing
#   --print-root   print the checkout's directory and exit
#
# Only the paths listed in freebsd.lock are checked out, and only their blobs are downloaded.
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

CHECK=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1 ;;
    --print-root) printf '%s\n' "${ORBSDK_FREEBSD}"; exit 0 ;;
    -h|--help) sed -n '2,11p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

LOCK="${ORBSDK_ROOT}/freebsd.lock"
COMMIT="$(awk -F': *' '/^commit:/{print $2; exit}' "${LOCK}")"
URL="$(awk '/^source:/{sub(/^source:[[:space:]]*/, ""); print; exit}' "${LOCK}")"
PATHS=()
while IFS= read -r p; do PATHS+=("${p}"); done < <(awk -F': *' '/^path:/{print $2}' "${LOCK}")
[[ ${#COMMIT} -eq 40 && -n ${URL} && ${#PATHS[@]} -gt 0 ]] || incomplete "freebsd.lock is incomplete"

DIR="${ORBSDK_FREEBSD}"

verify() {
  [[ -d ${DIR}/.git ]] || return 1
  local head; head="$(git -C "${DIR}" rev-parse HEAD 2>/dev/null)" || return 1
  [[ ${head} == "${COMMIT}" ]] || die "${DIR} is at ${head}, not the pinned ${COMMIT}"
  [[ -z "$(git -C "${DIR}" status --porcelain)" ]] || die "${DIR} has local changes; the pinned source is read-only"
  local want have
  want="$(printf '%s\n' "${PATHS[@]}")"
  have="$(git -C "${DIR}" sparse-checkout list)"
  [[ ${want} == "${have}" ]] || return 2
  return 0
}

if (( CHECK )); then
  verify || incomplete "no pinned FreeBSD checkout at ${DIR}; run scripts/fetch-freebsd.sh"
  printf 'ok       FreeBSD %s at %s\n' "${COMMIT:0:12}" "${DIR}"
  exit 0
fi

rc=0; verify || rc=$?
if (( rc == 1 )); then
  rm -rf "${DIR}"; mkdir -p "${DIR}"
  git -C "${DIR}" init -q
  git -C "${DIR}" remote add origin "${URL}"
  git -C "${DIR}" config core.sparseCheckout true
  git -C "${DIR}" sparse-checkout set --no-cone "${PATHS[@]}"
  git -C "${DIR}" fetch -q --depth 1 --filter=blob:none origin "${COMMIT}" || die "cannot fetch ${COMMIT} from ${URL}"
  git -C "${DIR}" -c advice.detachedHead=false checkout -q "${COMMIT}" || die "checkout of ${COMMIT} failed"
elif (( rc == 2 )); then
  # freebsd.lock gained or lost a path: widen or narrow the same checkout.
  git -C "${DIR}" sparse-checkout set --no-cone "${PATHS[@]}"
fi
verify || die "the checkout at ${DIR} does not match freebsd.lock"
printf 'ok       FreeBSD %s at %s (%s paths)\n' "${COMMIT:0:12}" "${DIR}" "${#PATHS[@]}"

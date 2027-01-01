#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Every check that needs neither a console nor a port's sources, a few at a time. A check that says "incomplete" or
# skips a part of itself is listed, so that a pass is not taken for more than it is.
#
#   tests/run.sh [--jobs N]        0 all passed · 1 one failed · 2 usage · 4 none failed, one was incomplete
#
# Not here: tests/libc and tests/sdk, which build the C library and the archive twice, and the ports' own builds.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JOBS=4
case "${1:-}" in "") ;; --jobs) JOBS="${2:?--jobs needs a number}" ;; *) sed -n '8p' "$0" >&2; exit 2 ;; esac

# <console> <command from the root>; "-" where the check does not depend on the console or names it itself
CHECKS="- abi/check.sh
- abi/gen-abi-md.py --check
- tests/env/check.sh
- tests/pins/check.sh
- ports/libretro-cores/cores.py --check
- tests/nids/check.sh
- tests/orbis-elf/check.sh
- tests/sysroot/check.sh
- tests/libc-fixes/check.sh
orbis tests/package/check.sh
prospero tests/package/check.sh
- tests/target/check.sh
orbis tests/portlibs/check.sh
orbis tests/vkloader/check.sh
orbis tests/x11/check.sh
orbis tests/examples/build.sh
orbis tests/console/build.sh
prospero tests/portlibs/check.sh
prospero tests/vkloader/check.sh
prospero tests/x11/check.sh
prospero tests/examples/build.sh
prospero tests/console/build.sh
orbis tests/orbabi/check.sh
prospero tests/orbabi/check.sh
prospero tests/prospero-abi/check.sh
prospero tests/prospero-elf/check.sh
prospero tests/prospero-link/check.sh
prospero tests/prospero-runtime/check.sh"

LOGS="$(mktemp -d)"
one() {
  local target="$1" name="$2" log start=${SECONDS} rc=0 word=ok
  shift; log="${LOGS}/$(printf '%s-%s' "${target}" "${name}" | tr '/' '-').log"
  if [[ ${target} == - ]]; then unset ORBSDK_TARGET; else export ORBSDK_TARGET="${target}"; fi
  case "$1" in *.py) python3 "${ROOT}/$1" "${@:2}" ;; *) bash "${ROOT}/$1" "${@:2}" ;; esac > "${log}" 2>&1 || rc=$?
  case "${rc}" in 0) ;; 4) word=incomplete ;; *) word=FAILED ;; esac
  printf '%-10s %4ss  %s%s\n' "${word}" "$((SECONDS - start))" "${name}" "$([[ ${target} == - ]] || printf ' (%s)' "${target}")"
  if (( rc != 0 )); then tail -4 "${log}" | sed 's/^/             /'; else grep -E '^ *(skip|note)' "${log}" | sed 's/^/             /'; fi
  printf '%s\n' "${rc}" > "${log%.log}.rc"
}
export -f one; export ROOT LOGS
# Each check's lines are printed together.
printf '%s\n' "${CHECKS}" | xargs -P "${JOBS}" -L 1 bash -c 'out="$(one "$@")"; printf "%s\n" "${out}"' _

codes="$(cat "${LOGS}"/*.rc)"; total="$(printf '%s\n' "${CHECKS}" | wc -l | tr -d ' ')"
failed="$(grep -cvxE '0|4' <<<"${codes}")"; missing="$(grep -cx 4 <<<"${codes}")"
printf '%s checks: %s failed, %s incomplete; logs in %s\n' "${total}" "${failed}" "${missing}" "${LOGS}"
[[ $(wc -l <<<"${codes}") -eq ${total} ]] || { printf 'FAILED  some checks left no result\n' >&2; exit 1; }
(( failed == 0 )) || exit 1
(( missing == 0 )) || exit 4

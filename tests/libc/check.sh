#!/usr/bin/env bash
# The FreeBSD libc extraction: the manifests are what the pinned source produces, the libc builds
# from them, every listed source becomes an object, and two clean builds are identical. ORB-18.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check || exit $?
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

# 1. The manifests. bmake is a maintainer tool, so its absence is reported, not failed.
rc=0; python3 "${ORBSDK_ROOT}/tools/freebsd-extract.py" --check || rc=$?
case ${rc} in
  0) ;;
  4) printf 'skip    manifests: bmake is not installed\n' ;;
  *) die "the manifests are not what freebsd.lock's commit produces; run tools/freebsd-extract.py" ;;
esac

# 2. Two clean builds, and the same archive from both.
bash "${ORBSDK_ROOT}/scripts/build-libc.sh" --clean >/dev/null || die "the libc does not build"
cp "${ORBSDK_BUILD}/libc/libc.a" "${WORK}/first.a"
bash "${ORBSDK_ROOT}/scripts/build-libc.sh" --clean >/dev/null || die "the libc does not build a second time"
cmp -s "${ORBSDK_BUILD}/libc/libc.a" "${WORK}/first.a" || die "two clean builds of libc.a differ"
printf 'ok      libc.a builds, and two clean builds are identical\n'

# 3. One object per listed source.
want="$(grep -cv '^#' "${ORBSDK_ROOT}/runtime/libc/sources.txt")"
have="$("${ORBSDK_LLVM_BIN}/llvm-ar" t "${ORBSDK_BUILD}/libc/libc.a" | wc -l | tr -d ' ')"
[[ ${want} == "${have}" ]] || die "sources.txt lists ${want} sources and libc.a has ${have} objects"
printf 'ok      %s sources, %s objects\n' "${want}" "${have}"

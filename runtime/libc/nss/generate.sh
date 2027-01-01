#!/usr/bin/env bash
# Copyright (c) 2027 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Make nsparser.c, nsparser.h and nslexer.c, the C library's reader of nsswitch.conf, from the pinned FreeBSD source.
# They are in the repository so that the libc is the same on every computer, and needs no yacc and no lex. Run this when
# freebsd.lock changes; tests/sysroot/check.sh says so. nix gives the pinned byacc, which FreeBSD uses too, and flex.
#
#   runtime/libc/nss/generate.sh
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/scripts/env.sh"
[[ $# -eq 0 ]] || { orbsdk_usage "$0" >&2; exit 2; }
command -v nix >/dev/null || { printf 'INCOMPLETE  nix is not on PATH\n' >&2; exit 4; }

OUT="${ORBSDK_ROOT}/runtime/libc/nss"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
cp "${ORBSDK_FREEBSD}"/lib/libc/net/{nsparser.y,nslexer.l} "${W}/"
# No #line, which would have the path of a file that is not here.
( cd "${W}" && nix shell "${ORBSDK_NIXPKGS}#byacc" "${ORBSDK_NIXPKGS}#flex" --command sh -c \
  'yacc -l -d -p _nsyy -o nsparser.c nsparser.y && flex -L -P_nsyy -o nslexer.c nslexer.l' ) || { printf 'FAILED  not generated\n' >&2; exit 1; }
for f in nsparser.c nsparser.h nslexer.c; do
  { printf '/* Made by generate.sh from FreeBSD %s. */\n' "${ORBSDK_FREEBSD_COMMIT}"; cat "${W}/${f}"; } > "${OUT}/${f}"
done
printf 'ok       %s\n' "${OUT}"

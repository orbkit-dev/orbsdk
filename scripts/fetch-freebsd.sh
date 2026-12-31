#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Fetch FreeBSD's source, for the C library and the headers. doc-20. The commit and the paths are in freebsd.lock.
#
#   scripts/fetch-freebsd.sh [--check|--print-root]
#
#   --check        verify what is there and download nothing
#   --print-root   print its directory
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
# shellcheck source=fetch-git.sh
source "${ORBSDK_ROOT}/scripts/fetch-git.sh"
[[ $# -le 1 ]] || { orbsdk_usage "$0" >&2; exit 2; }
fetch_git FreeBSD freebsd.lock "${ORBSDK_FREEBSD}" "$@"

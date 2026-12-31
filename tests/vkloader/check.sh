#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The Vulkan loader, on this computer: every command in the driver's header has a function, and the loader does not use a
# destroyed instance.
#
#   tests/vkloader/check.sh        0 ok · 1 failed · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

INC="${ORBSDK_PORTLIBS}/include"; SRC="${ORBSDK_ROOT}/runtime/vkloader"
[[ -f ${INC}/vulkan/vulkan_core.h ]] || incomplete "no Vulkan headers; run tools/orbis-portlib.sh build orbis-mesa"
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

H="${INC}/vulkan/vulkan_core.h"
python3 "${SRC}/gen.py" --header "${H}" --out "${WORK}/vkthunks.c" || die "gen.py failed"
"${CC:-cc}" -Wall -Wextra -Werror -I"${INC}" -I"${SRC}" "${SRC}/vkloader.c" "${WORK}/vkthunks.c" "${ORBSDK_ROOT}/tests/vkloader/instances.c" -o "${WORK}/instances" \
  || die "the loader does not compile here"
want="$(grep -oE 'VKAPI_CALL vk[A-Za-z0-9]+\(' "${H}" | grep -oE 'vk[A-Za-z0-9]+' | sort -u)"
have="$("${ORBSDK_LLVM_BIN}/llvm-nm" --defined-only "${WORK}/instances" | awk '{sub(/^_/, "", $3); print $3}' | grep -E '^vk[A-Z]' | sort -u)"
missing="$(comm -23 <(printf '%s\n' "${want}") <(printf '%s\n' "${have}"))"
[[ -n ${want} && -z ${missing} ]] || die "commands without a function: ${missing//$'\n'/ }"
printf 'ok       %s commands have a function\n' "$(wc -l <<<"${want}" | tr -d ' ')"
"${WORK}/instances" 2>/dev/null || die "the loader used a destroyed instance"
printf 'ok       a destroyed instance is not used again\n'

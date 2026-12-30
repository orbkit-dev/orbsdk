#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The Vulkan loader, on this computer: vkthunks.c is what gen.py makes of the driver's header, and the loader does
# not use a destroyed instance.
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

python3 "${SRC}/gen.py" --all --header "${INC}/vulkan/vulkan_core.h" --out "${WORK}/vkthunks.c" >/dev/null
cmp "${WORK}/vkthunks.c" "${SRC}/vkthunks.c" || die "vkthunks.c is not what gen.py --all writes from the driver's header"
printf 'ok       vkthunks.c matches the header of the driver\n'
# Not in the default log's directory: that is the console's.
"${CC:-cc}" -w -I"${INC}" -I"${SRC}" "${SRC}/vkloader.c" "${SRC}/vkthunks.c" "${ORBSDK_ROOT}/tests/vkloader/instances.c" -o "${WORK}/instances" \
  || die "the loader does not compile here"
"${WORK}/instances" 2>/dev/null || die "the loader used a destroyed instance"
printf 'ok       a destroyed instance is not used again\n'

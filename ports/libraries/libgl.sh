#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build libGL.a from Mesa's headers and install it into the portlibs prefix. Run by tools/orbis-portlib.sh build libgl.
# See doc-44.
#
# Exit codes: 0 ok · 1 failed · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

SRC="${ORBSDK_ROOT}/runtime/libgl"; B="${ORBSDK_WORK}/orbsdk-libgl"; P="${ORBSDK_PORTLIBS}"
MESA="${P}/lib/pkgconfig/orbis-mesa-gl.pc"
[[ -f ${P}/include/GL/glext.h && -f ${MESA} ]] || { printf 'INCOMPLETE  no Mesa in %s\n' "${P}" >&2; exit 4; }

mkdir -p "${B}"
python3 "${SRC}/gen.py" --headers "${P}/include/GL" --out "${B}/commands.c"
rm -f "${B}/libGL.a"
for f in "${SRC}/libgl.c" "${B}/commands.c"; do
  "${ORBSDK_BIN}/${ORBSDK_TARGET}-clang" -O2 -Wall -Wextra -Werror -ffunction-sections -fdata-sections -I"${SRC}" -I"${P}/include" \
    -c "${f}" -o "${B}/$(basename "${f}" .c).o"
done
"${ORBSDK_BIN}/${ORBSDK_TARGET}-ar" rcs "${B}/libGL.a" "${B}/libgl.o" "${B}/commands.o"
install -m 644 "${B}/libGL.a" "${P}/lib/libGL.a"
sed "s/@VERSION@/$(sed -n 's/^Version: *//p' "${MESA}")/" "${SRC}/gl.pc" > "${P}/lib/pkgconfig/gl.pc"

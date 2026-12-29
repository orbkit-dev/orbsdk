#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the PlayStation 5's picture, sound and pad test. orb-ps5.6.
# It has no package of its own: its eboot.bin replaces the one of tests/prospero-hello's title.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
set -euo pipefail
ORBSDK_TARGET=prospero
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
export ORBSDK_TARGET
W="${ORBSDK_WORK}/orbsdk-media-test"; mkdir -p "${W}/nids" "${W}/lib"
[[ -x ${ORBSDK_BIN}/prospero-clang++ && -f ${ORBSDK_SYSROOT}/usr/lib/liborbis.a ]] \
  || { printf 'INCOMPLETE  no PS5 runtime; run ORBSDK_TARGET=prospero scripts/build-runtimes.sh\n' >&2; exit 4; }
# Two functions the NID database does not name yet, added to a copy of it.
cp "${ORBSDK_ROOT}"/nids/prospero/*.yaml "${W}/nids/"
python3 -B - "${ORBSDK_ROOT}" "${W}/nids" <<'P'
import sys
root, out = sys.argv[1:]
sys.path.insert(0, f"{root}/tools/nids")
from nid import nid
near = '  - {"name": "sceVideoOutSetBufferAttribute",'
text = open(f"{root}/nids/prospero/libSceVideoOut.yaml").read()
assert text.count(near) == 1
new = "".join(f'  - {{"name": "{n}", "nid": "{nid(n)}", "type": "function", "args": "unknown"}}\n'
              for n in ("sceVideoOutRegisterBuffers2", "sceVideoOutSetBufferAttribute2") if f'"{n}"' not in text)
open(f"{out}/libSceVideoOut.yaml", "w").write(text.replace(near, new + near))
P
python3 -B "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${W}/nids" --out "${W}/lib" --llvm-bin "${ORBSDK_LLVM_BIN}" --library libSceVideoOut
"${ORBSDK_BIN}/prospero-clang++" -std=c++20 -O2 -Wall -Werror "${ORBSDK_ROOT}/tests/prospero-media/main.cpp" -o "${W}/media.elf" \
  "${W}/lib/libSceVideoOut.so" -lSceAudioOut -lScePad -lSceUserService -lSceSystemService
bash "${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${W}/media.elf"
"${ORBSDK_BIN}/prospero-elf" build "${W}/media.elf" --nids "${W}/nids" --oelf "${W}/media.oelf" --eboot "${W}/eboot.bin"
printf 'ok       %s\n' "${W}/eboot.bin"

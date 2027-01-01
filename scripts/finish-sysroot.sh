#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The last step of build-sdk.sh: the modules that a package ships, the notice, the ABI stamp, and the checks.
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
[[ $# -eq 0 ]] || { orbsdk_usage "$0" >&2; exit 2; }

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }

T="${ORBSDK_TARGET}"
OUT="${ORBSDK_SYSROOT}"
CLANG="${ORBSDK_BIN}/${T}-clang"

for a in libc.a libm.a libstdthreads.a libc++.a libc++abi.a libunwind.a libclang_rt.builtins-x86_64.a liborbis.a liborbsdk-overrides.a; do
  [[ -s ${OUT}/usr/lib/${a} ]] || die "the sysroot has no ${a}; run scripts/build-sdk.sh"
done
for a in "${OUT}"/usr/lib/*.a; do
  [[ ! -e ${a%.a}.so ]] || die "$(basename "${a%.a}").so would be linked in place of $(basename "${a}")"
done

for l in FreeBSD/NOTICES FreeBSD/COPYING-jemalloc LLVM/NOTICES LLVM/LICENSE-libcxx.TXT orbsdk/LICENSE; do
  [[ -s ${OUT}/usr/share/licenses/${l} ]] || die "the sysroot has no usr/share/licenses/${l}; run scripts/build-sdk.sh"
done

bash "${ORBSDK_ROOT}/runtime/sce-module/build.sh" "${OUT}/sce_module" || die "sce_module does not build"

# --- where each part is from ---
row() { printf '| %s | %s | %s |\n' "$@"; }
own="orbsdk (MIT or BSD-2-Clause, in each file)"
{
  printf '# Where this sysroot comes from\n\nAssembled by orbsdk (scripts/build-sdk.sh).\n\n| path | from | licence |\n|---|---|---|\n'
  row "usr/include, unless a row below names it" "FreeBSD stable/11 at ${ORBSDK_FREEBSD_COMMIT}, with orbsdk's patches (sysroot/patches/freebsd)" "BSD (in each file)"
  row "usr/include: the files of orbsdk's sysroot/headers and runtime/liborbis/include" "orbsdk" "${own}"
  if [[ ${T} == orbis ]]; then
    row "usr/include/orbis" "the OpenOrbis PS4 Toolchain, release toolchain-llvm-18.tar.gz (v0.5.4): the headers in orbsdk's sysroot/orbis-headers.txt" "the toolchain's terms (GPL-3.0)"
    row "usr/include/stb" "stb, from that toolchain" "public domain or MIT (in each file)"
  else
    row "usr/include/${T}" "[orbabi](https://github.com/orbkit-dev/orbabi) at ${ORBSDK_ORBABI_COMMIT}, generated from measurements of the console (decision-32)" "Unlicense; the descriptions marked FreeBSD are under usr/include/${T}/LICENSE-FreeBSD"
  fi
  row "usr/include/c++/v1, usr/lib/libc++.a, libc++abi.a, libc++experimental.a, libunwind.a, libclang_rt.builtins-x86_64.a" "LLVM ${ORBSDK_LLVM_VERSION}, built by orbsdk" "Apache-2.0 WITH LLVM-exception"
  row "usr/lib/libc.a, libm.a, libstdthreads.a" "FreeBSD stable/11 lib/libc, lib/msun and lib/libstdthreads, built by orbsdk (runtime/libc)" "BSD (in each file)"
  row "usr/lib/lib*.so (import stubs)" "generated from orbsdk's nids/" "BSD-2-Clause"
  row "usr/lib/crt1.o, crtlib.o, crttls.o, ldscripts, sce_module" "orbsdk" "${own}"
  row "usr/share/licenses" "the licence texts and copyright notices of the libraries in usr/lib" "see each text"
  row "usr/lib/liborbis.a, liborbsdk-overrides.a, and the empty libdl.a, libpthread.a, librt.a" "orbsdk" "${own}"
} > "${OUT}/NOTICE.md"
for f in "${OUT}"/usr/lib/*; do
  f="$(basename "${f}")"
  [[ ${f} == *.so ]] || grep -qF "${f}" "${OUT}/NOTICE.md" || die "NOTICE.md has no row for usr/lib/${f}"
done

# --- the headers are the console's ---
printf '#include <sys/param.h>\n#include <sys/types.h>\n#include <signal.h>\n_Static_assert(sizeof(mode_t) == 2 && SIGUSR1 == 30 && PAGE_SIZE == 16384, "not the kernel of the console");\n' |
  "${CLANG}" -x c -fsyntax-only - || die "the sysroot's headers are not the console's"
if [[ ${T} == prospero ]]; then   # doc-34; abi/check.sh has the PlayStation 4's table
  "${CLANG}" -DPROSPERO_ABI_CHECK_HEADERS -std=c11 -fsyntax-only "${ORBSDK_ROOT}/abi/prospero_abi.h" \
    || die "the sysroot's headers are not what was measured on the PlayStation 5"
fi

# --- the stamp that a portlib records (decision-17) ---
ABI="$(python3 "${ORBSDK_ROOT}/scripts/abi-stamp.py" "${OUT}")" || die "the ABI stamp could not be computed"
printf '%s\n' "${ABI}" > "${OUT}/.orbsdk-abi"
: > "${OUT}/.orbsdk-sysroot"
printf 'ok       %s: %s headers, %s libraries, ABI %s\n' "${OUT}" \
  "$(find "${OUT}/usr/include" -type f | wc -l | tr -d ' ')" "$(find "${OUT}/usr/lib" -type f | wc -l | tr -d ' ')" "${ABI}"

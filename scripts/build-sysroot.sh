#!/usr/bin/env bash
# Assemble a real sysroot for one ABI: build/sysroot-<abi>/usr/{include,lib}. ORB-11.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   usage: build-sysroot.sh [--abi narrow|wide]
#
# Headers are merged from layers, highest first: sysroot/headers-narrow (narrow only),
# sysroot/headers, the overlay's include/, the SDK's include/. For each path the highest layer
# wins, and its #include_next is replaced by the text of the same header from the layers below, so
# the result is one file per header and no #include_next. The SDK's libc++ 11 is left out.
#
# Libraries: the SDK's libc.a and import stubs, orbsdk's C++ runtime and replacements, the overlay
# (trimmed for narrow) with its libc16 objects and its MIT crt, and the kit runtime when it has been
# built. The SDK's own C++ runtime and GPL crt objects are left out (decision-2, ORB-5).
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

ABI=narrow
while [[ $# -gt 0 ]]; do
  case "$1" in
    --abi) shift; ABI="${1:?}" ;;
    -h|--help) sed -n '2,16p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
[[ ${ABI} == narrow || ${ABI} == wide ]] || { printf 'bad --abi: %s\n' "${ABI}" >&2; exit 2; }

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

PREFIX="$(orbsdk_prefix "${ABI}")"
OUT="$(orbsdk_sysroot "${ABI}")"
KIT_RUNTIME="${ORBSDK_WORK}/orbsdk-kit-runtime-${ABI}"

[[ -d ${ORBSDK_SDK}/include ]]                       || incomplete "no SDK at ${ORBSDK_SDK}"
[[ -s ${ORBSDK_COMPAT}/build/liborbis-compat.a ]]     || incomplete "no built overlay at ${ORBSDK_COMPAT}"
[[ -s ${ORBSDK_COMPAT}/build/crt/crt1.o ]]            || incomplete "no MIT crt in ${ORBSDK_COMPAT}/build/crt"
[[ -s ${PREFIX}/lib/libc++.a ]]                       || incomplete "no ${ABI} runtimes; run scripts/build-runtimes.sh --abi ${ABI}"
[[ -s ${PREFIX}/lib/liborbsdk-signal.a ]]             || incomplete "no liborbsdk-signal.a; run scripts/build-runtimes.sh --abi ${ABI}"
[[ -x ${ORBSDK_LLVM_BIN}/llvm-ar ]]                   || incomplete "no pinned LLVM; run scripts/fetch-llvm.sh"

rm -rf "${OUT}"
mkdir -p "${OUT}/usr/include" "${OUT}/usr/lib/pkgconfig" "${OUT}/usr/lib/cmake/orbsdk" "${OUT}/usr/lib/ldscripts" "${OUT}/usr/lib/libc16"

# --- headers ----------------------------------------------------------------------------------
LAYERS=()
[[ ${ABI} == narrow ]] && LAYERS+=("${ORBSDK_ROOT}/sysroot/headers-narrow")
LAYERS+=("${ORBSDK_ROOT}/sysroot/headers" "${ORBSDK_COMPAT}/include" "${ORBSDK_SDK}/include")
# The kit runtime's headers are sources in the kit; its library is added by tests/kit-runtime/build.sh.
for d in include ime data audio; do
  [[ -d ${ORBSDK_KIT}/runtime/${d} ]] && LAYERS+=("${ORBSDK_KIT}/runtime/${d}")
done

python3 - "${OUT}/usr/include" "${LAYERS[@]}" <<'PY' || die "header merge failed"
import os, re, sys
out, layers = sys.argv[1], sys.argv[2:]
NEXT = re.compile(r'^[ \t]*#[ \t]*include_next[ \t]*<([^>]+)>[ \t]*(?://.*|/\*.*)?$')
HEADER_EXT = ('.h', '.hpp', '.hh', '.inc', '.def', '')

def skip(layer, rel):
    # The SDK's libc++ 11 headers: orbsdk's libc++ is installed at the same path below.
    return layer.endswith('/include') and rel.split(os.sep)[0] == 'c++'

def find(rel, start):
    for i in range(start, len(layers)):
        p = os.path.join(layers[i], rel)
        if os.path.isfile(p) and not skip(layers[i], rel):
            return i, p
    return None, None

def merged(rel, start, chain=()):
    i, p = find(rel, start)
    if p is None:
        sys.exit(f"#include_next <{rel}> below layer {start} finds nothing (chain: {' -> '.join(chain)})")
    lines = open(p, encoding='utf-8', errors='surrogateescape').read().split('\n')
    res = []
    for ln in lines:
        m = NEXT.match(ln)
        if m:
            tgt = m.group(1)
            res.append(f'/* orbsdk: #include_next <{tgt}> merged from the layer below */')
            res.append(merged(tgt, i + 1, chain + (p,)))
            res.append(f'/* orbsdk: end of <{tgt}> */')
        else:
            res.append(ln)
    return '\n'.join(res)

rels = set()
for li, layer in enumerate(layers):
    for d, _, fs in os.walk(layer):
        for f in fs:
            rel = os.path.relpath(os.path.join(d, f), layer)
            if not skip(layer, rel):
                rels.add(rel)
n_merged = 0
for rel in sorted(rels):
    i, p = find(rel, 0)
    text = open(p, encoding='utf-8', errors='surrogateescape').read()
    dst = os.path.join(out, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if any(NEXT.match(l) for l in text.split('\n')):
        text = merged(rel, 0)
        n_merged += 1
    with open(dst, 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.write(text)
print(f"headers  {len(rels)} files, {n_merged} include_next chains merged")
PY
if grep -rlE '^[[:space:]]*#[[:space:]]*include_next' "${OUT}/usr/include" >/dev/null; then
  die "an #include_next survived the merge: $(grep -rlE '^[[:space:]]*#[[:space:]]*include_next' "${OUT}/usr/include" | head -3)"
fi
# orbsdk's libc++ headers, where the FreeBSD driver looks for them under a sysroot.
mkdir -p "${OUT}/usr/include/c++"
cp -R "${PREFIX}/include/c++/v1" "${OUT}/usr/include/c++/v1"

# --- libraries ----------------------------------------------------------------------------------
# The SDK's libc and import stubs, without its C++ runtime and crt objects.
for f in "${ORBSDK_SDK}"/lib/*; do
  b="$(basename "${f}")"
  case "${b}" in
    libc++.a|libc++abi.a|libc++experimental.a|libunwind.a) continue ;;   # decision-2
    crt1.o|crti.o|crtn.o|crtlib.o|crt_dyn.o|Scrt1.o|rcrt1.o) continue ;; # ORB-5
    README.md) continue ;;
  esac
  cp -R "${f}" "${OUT}/usr/lib/"
done
cp "${PREFIX}"/lib/libc++.a "${PREFIX}"/lib/libc++abi.a "${PREFIX}"/lib/libunwind.a "${OUT}/usr/lib/"
[[ -f ${PREFIX}/lib/libc++experimental.a ]] && cp "${PREFIX}/lib/libc++experimental.a" "${OUT}/usr/lib/"
cp "${PREFIX}/lib/liborbsdk-signal.a" "${OUT}/usr/lib/"
cp "${ORBSDK_COMPAT}"/build/crt/*.o "${OUT}/usr/lib/"
cp "${ORBSDK_ROOT}/sysroot/ldscripts/orbis.ld" "${OUT}/usr/lib/ldscripts/"
cp "${ORBSDK_COMPAT}"/build/libc16/libc16_*.o "${OUT}/usr/lib/libc16/" 2>/dev/null || true

# The overlay. For narrow, without orbis_stat.o, whose three jobs are split between the headers and
# liborbsdk-transitional.a (doc-6).
if [[ ${ABI} == narrow ]]; then
  [[ -s ${PREFIX}/lib/liborbsdk-transitional.a ]] || incomplete "no liborbsdk-transitional.a; run scripts/build-runtimes.sh --abi narrow"
  cp "${PREFIX}/lib/liborbsdk-transitional.a" "${OUT}/usr/lib/"
  stage="$(mktemp -d)"; ( cd "${stage}" && "${ORBSDK_LLVM_BIN}/llvm-ar" x "${ORBSDK_COMPAT}/build/liborbis-compat.a" )
  rm -f "${stage}/orbis_stat.o"
  "${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${OUT}/usr/lib/liborbis-compat.a" "${stage}"/*.o
  rm -rf "${stage}"
else
  cp "${ORBSDK_COMPAT}/build/liborbis-compat.a" "${OUT}/usr/lib/"
fi
# Kept across a rebuild of the sysroot: tests/kit-runtime/build.sh installs it here.
[[ -s ${KIT_RUNTIME}/liborbis-runtime.a ]] && cp "${KIT_RUNTIME}/liborbis-runtime.a" "${OUT}/usr/lib/" || true

# --- the link, described once for pkg-config and CMake -------------------------------------------
WHOLE="-lorbis-compat -lorbsdk-signal"
[[ ${ABI} == narrow ]] && WHOLE="${WHOLE} -lorbsdk-transitional"
cat > "${OUT}/usr/lib/pkgconfig/orbsdk.pc" <<EOF
prefix=\${pcfiledir}/../..
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: orbsdk
Description: PlayStation 4 runtime: the overlay, orbsdk's replacements and C++ runtime, libc, libkernel (${ABI} ABI)
Version: 0
Libs: -L\${libdir} -Wl,--whole-archive ${WHOLE} -Wl,--no-whole-archive -lc++ -lc++abi -lunwind -lc -lkernel \${libdir}/crt1.o
Cflags: -D__PS4__ -DPS4 -DORBIS -D__ORBIS__ -D_BSD_SOURCE=1
EOF
cat > "${OUT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake" <<EOF
# orbsdk sysroot, ${ABI} ABI. Generated by scripts/build-sysroot.sh; see cmake/orbsdk.cmake.
set(ORBSDK_SYSROOT_ABI "${ABI}")
set(ORBSDK_SYSROOT_WHOLE_ARCHIVE "${WHOLE}")
EOF
printf '%s\n' "${ABI}" > "${OUT}/.orbsdk-${ABI}"

# --- prove the ABI of what was assembled ------------------------------------------------------------
want=2; [[ ${ABI} == wide ]] && want=4
printf '#include <sys/types.h>\n#include <signal.h>\n_Static_assert(sizeof(mode_t) == %d, "wrong ABI");\n_Static_assert(SIGUSR1 == 30, "signal.h is not orbsdk'"'"'s");\n' "${want}" > "${OUT}/.probe.c"
"${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 --sysroot="${OUT}" -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 \
  -fsyntax-only "${OUT}/.probe.c" || die "the assembled sysroot is not the ${ABI} ABI"
rm -f "${OUT}/.probe.c"
printf 'ok       %s (%s ABI): %s headers, %s libraries\n' "${OUT}" "${ABI}" \
  "$(find "${OUT}/usr/include" -type f | wc -l | tr -d ' ')" "$(find "${OUT}/usr/lib" -type f | wc -l | tr -d ' ')"

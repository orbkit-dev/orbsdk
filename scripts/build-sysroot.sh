#!/usr/bin/env bash
# Assemble the sysroot: build/sysroot/usr/{include,lib}. ORB-11.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   usage: build-sysroot.sh
#
# Headers are merged from layers, highest first: sysroot/headers (orbsdk's own headers), liborbis's
# headers, FreeBSD 11's (sysroot/freebsd-headers.txt from the pinned source, with the patches in
# sysroot/patches/freebsd; ORB-18, decision-3, doc-20), and the SDK's non-libc directories. For each path the
# highest layer wins, and its #include_next is replaced by the text of the same header from the
# layers below, so the result is one file per header and no #include_next.
#
# Libraries: the SDK's libc.a; import stubs generated from nids/ (ORB-12); from build/prefix, orbsdk's
# C++ runtime, the replacements, runtime/libc-fixes (the overlay without its stat translation, and its
# libc16 objects), orbsdk's crt (runtime/crt, ORB-36) and liborbis (ORB-40). The SDK's own C++
# runtime and GPL crt objects are left out (decision-2, ORB-5).
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) sed -n '2,16p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

PREFIX="${ORBSDK_PREFIX}"
OUT="${ORBSDK_SYSROOT}"

[[ -d ${ORBSDK_SDK}/include ]]                       || incomplete "no SDK at ${ORBSDK_SDK}"
[[ -s ${PREFIX}/lib/liborbis-compat.a ]]              || incomplete "no libc-fixes; run scripts/build-runtimes.sh"
[[ -s ${PREFIX}/lib/crt/crt1.o ]]                     || incomplete "no crt; run scripts/build-runtimes.sh"
[[ -s ${PREFIX}/lib/libc++.a ]]                       || incomplete "no runtimes; run scripts/build-runtimes.sh"
[[ -s ${PREFIX}/lib/liborbsdk-signal.a ]]             || incomplete "no liborbsdk-signal.a; run scripts/build-runtimes.sh"
[[ -s ${PREFIX}/lib/liborbis.a ]]                     || incomplete "no liborbis.a; run scripts/build-runtimes.sh"
[[ -x ${ORBSDK_LLVM_BIN}/llvm-ar ]]                   || incomplete "no pinned LLVM; run scripts/fetch-llvm.sh"
bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check >/dev/null || incomplete "no pinned FreeBSD source; run scripts/fetch-freebsd.sh"

rm -rf "${OUT}"
mkdir -p "${OUT}/usr/include" "${OUT}/usr/lib/pkgconfig" "${OUT}/usr/lib/cmake/orbsdk" "${OUT}/usr/lib/ldscripts" "${OUT}/usr/lib/libc16"

# --- headers ----------------------------------------------------------------------------------
# FreeBSD's headers, installed the way include/Makefile installs them: a file per manifest line, a
# relative link where the line says @, osreldate.h from sys/param.h as include/mk-osreldate.sh
# makes it. Then the corrections, each a patch that cites its measurement.
FBINC="${ORBSDK_BUILD}/freebsd-include"
rm -rf "${FBINC}"; mkdir -p "${FBINC}"
while read -r dst src; do
  [[ -z ${dst} || ${dst} == \#* ]] && continue
  mkdir -p "${FBINC}/$(dirname "${dst}")"
  if [[ ${src} == @* ]]; then
    ln -s "$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], os.path.dirname(sys.argv[2])))' "${src#@}" "${dst}")" "${FBINC}/${dst}"
  else
    cp "${ORBSDK_FREEBSD}/${src}" "${FBINC}/${dst}"
  fi
done < "${ORBSDK_ROOT}/sysroot/freebsd-headers.txt"
reldate="$(awk '/^#define[[:space:]]+__FreeBSD_version/{print $3; exit}' "${ORBSDK_FREEBSD}/sys/sys/param.h")"
[[ -n ${reldate} ]] || die "no __FreeBSD_version in sys/sys/param.h"
printf '/* orbsdk: generated from sys/sys/param.h, as include/mk-osreldate.sh does. */\n#ifndef _OSRELDATE_H_\n#define _OSRELDATE_H_\n#define __FreeBSD_version %s\n#endif\n' "${reldate}" > "${FBINC}/osreldate.h"
for p in "${ORBSDK_ROOT}"/sysroot/patches/freebsd/*.patch; do
  patch -s -p1 -d "${FBINC}" --no-backup-if-mismatch < "${p}" || die "$(basename "${p}") does not apply"
done
# The SDK's headers that are not its libc: Sony's API and the libraries the SDK ships.
SDKINC="${ORBSDK_BUILD}/sdk-include"
rm -rf "${SDKINC}"; mkdir -p "${SDKINC}"
for d in orbis EGL GLES2 KHR SDL2 freetype stb ft2build.h; do
  [[ -e ${ORBSDK_SDK}/include/${d} ]] || die "the SDK has no include/${d}"
  cp -R "${ORBSDK_SDK}/include/${d}" "${SDKINC}/"
done

LAYERS=()
LAYERS+=("${ORBSDK_ROOT}/sysroot/headers" "${ORBSDK_ROOT}/runtime/liborbis/include" "${FBINC}" "${SDKINC}")

python3 - "${OUT}/usr/include" "${LAYERS[@]}" <<'PY' || die "header merge failed"
import os, re, sys
out, layers = sys.argv[1], sys.argv[2:]
NEXT = re.compile(r'^[ \t]*#[ \t]*include_next[ \t]*<([^>]+)>[ \t]*(?://.*|/\*.*)?$')
HEADER_EXT = ('.h', '.hpp', '.hh', '.inc', '.def', '')

def skip(layer, rel):
    return False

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
# The SDK's libc, without its C++ runtime, crt objects and import stubs.
for f in "${ORBSDK_SDK}"/lib/*; do
  b="$(basename "${f}")"
  case "${b}" in
    libc++.a|libc++abi.a|libc++experimental.a|libunwind.a) continue ;;   # decision-2
    crt1.o|crti.o|crtn.o|crtlib.o|crt_dyn.o|Scrt1.o|rcrt1.o) continue ;; # ORB-5
    *.so) continue ;;                                                     # ORB-12, below
    README.md) continue ;;
  esac
  cp -R "${f}" "${OUT}/usr/lib/"
done
# The import stubs, generated from orbsdk's NID database (nids/). ORB-12. Not the module libc's
# library libc: -lc is the SDK's libc.a, and a libc.so beside it would be found first.
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${ORBSDK_ROOT}/nids" --out "${OUT}/usr/lib" \
  --llvm-bin "${ORBSDK_LLVM_BIN}" --exclude libc || die "import stub generation failed"
for a in "${OUT}"/usr/lib/*.a; do
  [[ ! -e ${a%.a}.so ]] || die "$(basename "${a%.a}").so would take -l$(basename "${a%.a}" | sed 's/^lib//') from $(basename "${a}")"
done
cp "${PREFIX}"/lib/libc++.a "${PREFIX}"/lib/libc++abi.a "${PREFIX}"/lib/libunwind.a "${OUT}/usr/lib/"
[[ -f ${PREFIX}/lib/libc++experimental.a ]] && cp "${PREFIX}/lib/libc++experimental.a" "${OUT}/usr/lib/"
cp "${PREFIX}/lib/liborbsdk-signal.a" "${OUT}/usr/lib/"
cp "${PREFIX}"/lib/crt/*.o "${OUT}/usr/lib/"
cp "${ORBSDK_ROOT}/sysroot/ldscripts/orbis.ld" "${OUT}/usr/lib/ldscripts/"
cp "${PREFIX}"/lib/libc16/libc16_*.o "${OUT}/usr/lib/libc16/"

# The overlay's corrections, built by scripts/build-runtimes.sh from runtime/libc-fixes (ORB-39), and
# the stat routing that replaced its layout translation (doc-6, decision-16).
[[ -s ${PREFIX}/lib/liborbsdk-transitional.a ]] || incomplete "no liborbsdk-transitional.a; run scripts/build-runtimes.sh"
cp "${PREFIX}/lib/liborbsdk-transitional.a" "${PREFIX}/lib/liborbis-compat.a" "${OUT}/usr/lib/"
cp "${PREFIX}/lib/liborbis.a" "${OUT}/usr/lib/"

# --- the link, described once for pkg-config and CMake -------------------------------------------
WHOLE="-lorbis-compat -lorbsdk-signal -lorbsdk-transitional"
# The same link as cmake/orbsdk.cmake, for a build that is not CMake: after the program's objects,
#   clang --target=x86_64-unknown-freebsd11 --sysroot=<sysroot> <objects> $(pkg-config --libs orbsdk)
LIBC16="$(cd "${OUT}/usr/lib/libc16" && ls libc16_*.o | LC_ALL=C sort | sed 's|^|${libdir}/libc16/|' | tr '\n' ' ')"
cat > "${OUT}/usr/lib/pkgconfig/orbsdk.pc" <<EOF
prefix=\${pcfiledir}/../..
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: orbsdk
Description: PlayStation 4 runtime: liborbis, the overlay, orbsdk's replacements and C++ runtime, libc, libkernel
Version: 0
Libs: -nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64 -Wl,--script=\${libdir}/ldscripts/orbis.ld -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr -Wl,--no-rosegment -L\${libdir} -Wl,--whole-archive ${WHOLE} -Wl,--no-whole-archive ${LIBC16} -lorbis -lc++ -lc++abi -lunwind -lc -lkernel -Wl,--push-state,--as-needed -lSceRandom -lSceSysmodule -Wl,--pop-state \${libdir}/crt1.o
Cflags: -fPIC -funwind-tables -D__PS4__ -DPS4 -DORBIS -D__ORBIS__ -D_BSD_SOURCE=1
EOF
# A loadable module (.prx): crtlib.o instead of crt1.o. The corrections are linked by name rather
# than whole, as the predecessor's modules did; a module carries its own copy of libc (ORB-42.3).
cat > "${OUT}/usr/lib/pkgconfig/orbsdk-module.pc" <<EOF
prefix=\${pcfiledir}/../..
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: orbsdk-module
Description: PlayStation 4 loadable module (.prx) on orbsdk
Version: 0
Libs: -nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64 -Wl,--script=\${libdir}/ldscripts/orbis.ld -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr -Wl,--no-rosegment -L\${libdir} -lorbis-compat -lorbsdk-signal -lorbsdk-transitional ${LIBC16} -lorbis -lc++ -lc++abi -lunwind -lc -lkernel -Wl,--push-state,--as-needed -lSceRandom -lSceSysmodule -Wl,--pop-state \${libdir}/crtlib.o
Cflags: -fPIC -funwind-tables -D__PS4__ -DPS4 -DORBIS -D__ORBIS__ -D_BSD_SOURCE=1
EOF
cat > "${OUT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake" <<EOF
# orbsdk sysroot. Generated by scripts/build-sysroot.sh; see cmake/orbsdk.cmake.
set(ORBSDK_SYSROOT_WHOLE_ARCHIVE "${WHOLE}")
EOF
# --- the compiler driver: <root>/bin (ORB-13) --------------------------------------------------
# orbis-clang is the pinned clang with a config file: the flags above, once, for every build system.
# The config files are the link of cmake/orbsdk.cmake before ORB-13 and of orbsdk-module.pc;
# $-prefixed options go after the inputs. Paths are relative to <CFGDIR>, so the root can move.
BIN="$(dirname "${OUT}")/bin"
rm -rf "${BIN}"; mkdir -p "${BIN}" "$(dirname "${OUT}")/share/orbsdk"
cp "${ORBSDK_ROOT}"/toolchain/{orbis-clang,orbis-pkg-config,orbis-cmake,orbis-create-fself,orbis.ini} "${BIN}/"
ln -s orbis-clang "${BIN}/orbis-clang++"
ln -s "$(dirname "${ORBSDK_LLVM_BIN}")" "${BIN}/llvm"
# A checkout's OpenOrbis tools, where an installed root has its own copy (orbis-create-fself).
mkdir -p "$(dirname "${OUT}")/libexec"; rm -f "$(dirname "${OUT}")/libexec/openorbis"
ln -s "${ORBSDK_SDK}" "$(dirname "${OUT}")/libexec/openorbis"
# llvm-ar and llvm-objcopy take their mode from the name they are called by.
for t in ar ranlib strip nm objcopy; do ln -s "llvm/bin/llvm-${t}" "${BIN}/orbis-${t}"; done
rm -f "$(dirname "${OUT}")/share/orbsdk/cmake"; ln -s "${ORBSDK_ROOT}/cmake" "$(dirname "${OUT}")/share/orbsdk/cmake"
L='<CFGDIR>/../sysroot/usr/lib'
{
  echo "# orbsdk: target, sysroot and compile flags. Generated by scripts/build-sysroot.sh; ORB-13."
  echo "--target=x86_64-unknown-freebsd11"
  echo "--sysroot=<CFGDIR>/../sysroot"
  echo "-fPIC -funwind-tables -D__PS4__ -DPS4 -DORBIS -D__ORBIS__ -D_BSD_SOURCE=1"
  echo "# .init_array is clang's default for this triple already (doc-3); stated, not load-bearing."
  echo "-fuse-init-array"
  echo "# Driver options, which a \$-option cannot carry. -nostdlib: the link below is complete."
  echo "-nostdlib -fuse-ld=lld -pie"
} > "${BIN}/orbis-common.cfg"
libc16_objs="$(cd "${OUT}/usr/lib/libc16" && ls libc16_*.o | LC_ALL=C sort | sed "s|^|${L}/libc16/|" | tr '\n' ' ')"
link_cfg() {  # $1: exe|module
  echo "@orbis-common.cfg"
  if [[ $1 == exe ]]; then
    # The corrections and the libc16 objects BEFORE the program's objects, as -Wl so that a compile
    # does not see them as inputs: their initialisers run first (orbis_paths has one). doc-16.
    printf -- '-Wl,--whole-archive'; for w in ${WHOLE}; do printf ' %s' "${w}"; done; printf ' -Wl,--no-whole-archive\n'
    for o in ${libc16_objs}; do printf -- '-Wl,%s ' "${o}"; done; echo
  fi
  echo "# The rest of the link, after the inputs."
  echo "\$-Wl,-m,elf_x86_64 \$-Wl,--script=${L}/ldscripts/orbis.ld \$-Wl,-z,max-page-size=0x4000 \$-Wl,--eh-frame-hdr \$-Wl,--no-rosegment \$-L${L}"
  if [[ $1 == module ]]; then
    # A module takes the corrections by name, after its objects (orbsdk-module.pc).
    for w in ${WHOLE}; do printf '$%s ' "${w}"; done; echo
    for o in ${libc16_objs}; do printf '$%s ' "${o}"; done; echo
  fi
  echo "\$-lorbis \$-lc++ \$-lc++abi \$-lunwind \$-lc \$-lkernel \$-Wl,--push-state,--as-needed \$-lSceRandom \$-lSceSysmodule \$-Wl,--pop-state"
  if [[ $1 == exe ]]; then echo "\$${L}/crt1.o"; else echo "\$${L}/crtlib.o"; fi
}
for k in exe module; do
  what="an executable"; [[ ${k} == module ]] && what="a loadable module (.prx)"
  { echo "# orbsdk: ${what} link. Generated by scripts/build-sysroot.sh; ORB-13."; link_cfg "${k}"; } > "${BIN}/orbis-${k}.cfg"
  printf '# orbsdk: C++. Generated by scripts/build-sysroot.sh; ORB-13.\n@orbis-%s.cfg\n-include orbis_prefix.h\n' "${k}" > "${BIN}/orbis-${k}++.cfg"
done

# --- provenance: what the sysroot takes from where (ORB-37) -----------------------------------------
OO_VER="$(grep -m1 -oE 'v[0-9]+\.[0-9]+\.[0-9]+' "${ORBSDK_SDK}/CHANGELOG.md" 2>/dev/null || echo unknown)"
cat > "${OUT}/NOTICE.md" <<NOTICE
# Where this sysroot comes from

Assembled by orbsdk's scripts/build-sysroot.sh.

| path | from | licence |
|---|---|---|
| usr/include, highest layer | orbsdk sysroot/headers (orbsdk's own headers) | orbsdk (MIT / BSD-2-Clause) |
| usr/include, second layer | orbsdk runtime/liborbis/include | MIT |
| usr/include, third layer | FreeBSD stable/11 at ${reldate:+__FreeBSD_version ${reldate}, }$(awk -F': *' '/^commit:/{print substr($2,1,12); exit}' "${ORBSDK_ROOT}/freebsd.lock"), with orbsdk's patches (sysroot/patches/freebsd) | BSD (each file's own header) |
| usr/include/{orbis,EGL,GLES2,KHR,SDL2,freetype,stb}, ft2build.h | the OpenOrbis PS4 Toolchain ${OO_VER}, include/ | the OpenOrbis toolchain's terms (its LICENSE, GPL-3.0) |
| usr/include/c++/v1, usr/lib/libc++.a, libc++abi.a, libunwind.a | LLVM ${ORBSDK_LLVM_VERSION}, built by orbsdk | Apache-2.0 WITH LLVM-exception |
| usr/lib/libc.a | the OpenOrbis PS4 Toolchain ${OO_VER} (musl) | MIT |
| usr/lib/libc16/*.o | members of that libc.a with symbols renamed | MIT |
| usr/lib/lib*.so (import stubs) | generated from orbsdk nids/ (doc-18) | BSD-2-Clause |
| usr/lib/crt1.o, crtlib.o | orbsdk runtime/crt (doc-19) | BSD-2-Clause |
| usr/lib/liborbis*.a, liborbsdk-*.a | orbsdk runtime/ | MIT |
NOTICE

# The ABI stamp: a hash of every header, by path and content. Portlibs record it (decision-17).
ABI="$(python3 - "${OUT}/usr/include" <<'PY'
import hashlib, os, sys
root, h = sys.argv[1], hashlib.sha256()
for d, _, fs in sorted(os.walk(root)):
    for f in sorted(fs):
        p = os.path.join(d, f)
        h.update(os.path.relpath(p, root).encode() + b"\0" + hashlib.sha256(open(p, "rb").read()).digest())
print(h.hexdigest()[:16])
PY
)"
printf 'set(ORBSDK_SYSROOT_ABI "%s")\n' "${ABI}" >> "${OUT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake"
printf '%s\n' "${ABI}" > "${OUT}/.orbsdk-abi"
: > "${OUT}/.orbsdk-sysroot"

# --- prove the headers are the kernel's ---------------------------------------------------------------
printf '#include <sys/types.h>\n#include <signal.h>\n_Static_assert(sizeof(mode_t) == 2, "mode_t is not the kernel'"'"'s");\n_Static_assert(SIGUSR1 == 30, "signal.h is not orbsdk'"'"'s");\n' > "${OUT}/.probe.c"
"${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 --sysroot="${OUT}" -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 \
  -fsyntax-only "${OUT}/.probe.c" || die "the assembled sysroot does not have the kernel's struct stat and signals"
rm -f "${OUT}/.probe.c"
printf 'ok       %s: %s headers, %s libraries, ABI %s\n' "${OUT}" \
  "$(find "${OUT}/usr/include" -type f | wc -l | tr -d ' ')" "$(find "${OUT}/usr/lib" -type f | wc -l | tr -d ' ')" "${ABI}"

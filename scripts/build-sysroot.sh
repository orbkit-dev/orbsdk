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
# Libraries: orbsdk's libc.a and libm.a, FreeBSD's (build/libc, scripts/build-libc.sh; ORB-57);
# import stubs generated from nids/ (ORB-12); from build/prefix, orbsdk's C++ runtime and liborbis
# (ORB-40); orbsdk's crt, built here from runtime/crt (ORB-36). Nothing from the SDK's lib/ any more
# (ORB-74): the one thing taken from it, libSDL2*.a, was an older SDL than the portlib beside it.
# The SDK's musl and its libraries, C++ runtime and GPL crt objects are left out (decision-2,
# decision-4, ORB-5).
#
# What is missing is skipped rather than fatal, because the build order is a cycle (doc-10).
# scripts/build-sdk.sh runs it in order, the last time with --final: then a missing part is a failure.
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

FINAL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --final) FINAL=1 ;;
    -h|--help) sed -n '2,16p' "$0" >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

T="${ORBSDK_TARGET}"
PREFIX="${ORBSDK_PREFIX}"
OUT="${ORBSDK_SYSROOT}"

[[ ${T} != orbis || -d ${ORBSDK_SDK}/include ]]     || incomplete "no SDK at ${ORBSDK_SDK}"
[[ -x ${ORBSDK_LLVM_BIN}/llvm-ar ]]                   || incomplete "no pinned LLVM; run scripts/fetch-llvm.sh"
bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check >/dev/null || incomplete "no pinned FreeBSD source; run scripts/fetch-freebsd.sh"
[[ ${T} == orbis ]] || bash "${ORBSDK_ROOT}/scripts/fetch-orbabi.sh" --check >/dev/null \
  || incomplete "no pinned orbabi; run scripts/fetch-orbabi.sh"

rm -rf "${OUT}"
mkdir -p "${OUT}/usr/include" "${OUT}/usr/lib/pkgconfig" "${OUT}/usr/lib/cmake/orbsdk" "${OUT}/usr/lib/ldscripts"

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
# <threads.h> ships beside its library rather than in include/, so the manifest does not carry it.
cp "${ORBSDK_FREEBSD}/lib/libstdthreads/threads.h" "${FBINC}/threads.h"
for p in "${ORBSDK_ROOT}"/sysroot/patches/freebsd/*.patch; do
  patch -s -p1 -d "${FBINC}" --no-backup-if-mismatch < "${p}" || die "$(basename "${p}") does not apply"
done
# The SDK's headers that are not its libc: Sony's API and the libraries the SDK ships.
#
# ⚠ AND NOT A HEADER A PORTLIB SUPERSEDES. This list used to carry EGL, GLES2, KHR and SDL2 as
# well, and every one of those 89 headers had a newer copy in the portlibs prefix — SDL2 2.0.9 here
# against 2.32.10 there, the SDK's Khronos headers against Mesa's. Not one of the 89 was identical.
# The sysroot's usr/include is on the default search path because of --sysroot, while the portlib's
# include/ arrives only as an -I, through find_package or pkg-config. So a build that wrote
# `#include <SDL2/SDL.h>` and `-lSDL2` compiled against 2.0.9, linked the SDK's archive, and nobody
# found out: both trees were present, so the ABI stamp (decision-17) hashed consistently and
# orbsdk_verify() checks libc facts only.
#
# The rule that replaces the list: the sysroot carries what the platform is, and a portlib carries
# what a program chooses. Sony's API (orbis/) is the platform. SDL and GL are a choice, and a choice
# has one source. tools/orbis-portlib.sh check enforces it for every future portlib. See ORB-74,
# decision-26, doc-10.
#
# ⚠ FREETYPE WAS ON THIS LIST AND WAS CALLED THE PLATFORM, and it is not: a font library is a choice
# by exactly the rule above. It is ports/freetype.recipe now, with its licence staged the way SDL2's
# and zlib's are (ORB-89, decision-28). What made the answer measurable rather than a preference:
# there is no libSceFreeType.sprx on the console, libSceFont does not depend on FreeType at all, and
# Sony's headers are 2.5.1 from 2013 — so the system copy buys nothing a current build does not.
#
# ⚠ AND THE SHADOW CHECK WOULD NOT HAVE CAUGHT THE OVERLAP. FreeType installs under
# include/freetype2/, so the prefix's freetype2/ft2build.h and the sysroot's ft2build.h are different
# paths and check_shadow compares paths. `#include <ft2build.h>` would still have reached 2.5.1 while
# -I...//freetype2 offered 2.14 — the SDL2 trap with no test watching. The headers had to go for the
# rule's sake, not because something failed.
#
# stb stays: it is header-only, no portlib replaces it, and it ships its own licence terms inline.
#
# ⚠ AND orbis/ IS NO LONGER A DIRECTORY COPY. `cp -R orbis` staged 189 headers of which 161 were
# reached by nothing in this tree or in any product fork — they were hashed into the ABI stamp and
# shipped anyway. sysroot/orbis-headers.txt lists the 28 that are reached: 13 included by name and 15
# pulled in by those 13. It is a tracked manifest for the same reason freebsd-headers.txt is one, so
# the set is reviewable in git instead of implied by a copy. ORB-92, and it is the surface ORB-79.2
# has to replace.
SDKINC="${ORBSDK_BUILD}/sdk-include"
rm -rf "${SDKINC}"; mkdir -p "${SDKINC}"
MISSING=(); orbis_n=0; ORBIS_AVAILABLE=0
if [[ ${T} == orbis ]]; then
[[ -e ${ORBSDK_SDK}/include/stb ]] || die "the SDK has no include/stb"
cp -R "${ORBSDK_SDK}/include/stb" "${SDKINC}/"
orbis_n=0
while read -r h; do
  [[ -z ${h} || ${h} == \#* ]] && continue
  [[ -f ${ORBSDK_SDK}/include/${h} ]] || die "sysroot/orbis-headers.txt lists ${h} and the SDK has no include/${h}"
  mkdir -p "${SDKINC}/$(dirname "${h}")"
  cp "${ORBSDK_SDK}/include/${h}" "${SDKINC}/${h}"
  orbis_n=$((orbis_n+1))
done < "${ORBSDK_ROOT}/sysroot/orbis-headers.txt"
(( orbis_n )) || die "sysroot/orbis-headers.txt lists no header"
ORBIS_AVAILABLE="$(find "${ORBSDK_SDK}/include/orbis" -name '*.h' | wc -l | tr -d ' ')"
printf 'orbis    %s of %s headers from the SDK (sysroot/orbis-headers.txt; ORB-92)\n' "${orbis_n}" "${ORBIS_AVAILABLE}"
LAYERS=("${ORBSDK_ROOT}/sysroot/headers" "${ORBSDK_ROOT}/runtime/liborbis/include" "${FBINC}" "${SDKINC}")
else
  # No OpenOrbis header reaches this target (decision-32), and liborbis's own headers include them.
  # orbabi's terms travel with its headers: some descriptions in them are FreeBSD's.
  mkdir -p "${SDKINC}/${T}"
  cp "${ORBSDK_ORBABI}/include/${T}"/*.h "${ORBSDK_ORBABI}/include"/{UNLICENSE,LICENSE-FreeBSD} "${SDKINC}/${T}/" \
    || die "orbabi has no declarations for ${T}"
  LAYERS=("${ORBSDK_ROOT}/sysroot/headers" "${FBINC}" "${SDKINC}")
fi

ORBSDK_TARGET="${T}" python3 - "${OUT}/usr/include" "${LAYERS[@]}" <<'PY' || die "header merge failed"
import os, re, sys
out, layers = sys.argv[1], sys.argv[2:]
NEXT = re.compile(r'^[ \t]*#[ \t]*include_next[ \t]*<([^>]+)>[ \t]*(?://.*|/\*.*)?$')
HEADER_EXT = ('.h', '.hpp', '.hh', '.inc', '.def', '')

def skip(layer, rel):
    return os.environ["ORBSDK_TARGET"] != "orbis" and rel.startswith("orbis" + os.sep)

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
if [[ -d ${PREFIX}/include/c++/v1 ]]; then
  mkdir -p "${OUT}/usr/include/c++"
  cp -R "${PREFIX}/include/c++/v1" "${OUT}/usr/include/c++/v1"
else
  MISSING+=("the C++ runtime (scripts/build-runtimes.sh)")
fi

# --- libraries ----------------------------------------------------------------------------------
# The C library: FreeBSD's, over libkernel (decision-4, doc-20, doc-21). libpthread, libdl and librt
# are empty, as their functions are libkernel's or the libc's; -lpthread still links.
if [[ -s ${ORBSDK_BUILD}/libc/libc.a ]]; then
  cp "${ORBSDK_BUILD}/libc/libc.a" "${ORBSDK_BUILD}/libc/libm.a" \
     "${ORBSDK_BUILD}/libc/libstdthreads.a" "${OUT}/usr/lib/"
else
  MISSING+=("the C library (scripts/build-libc.sh)")
fi
for l in pthread dl rt; do "${ORBSDK_LLVM_BIN}/llvm-ar" rc "${OUT}/usr/lib/lib${l}.a"; done
# No libSDL2*.a here. It used to be copied from the SDK, with the reason "built against its own
# headers above" — which is the coupling, not a justification for it: the headers above were 2.0.9
# and the portlib is 2.32.10, so -lSDL2 resolved to whichever archive the link line reached first
# and the compile had already picked the wrong declarations. libSDL2_image.a and libSDL2main.a went
# with it; no port in this tree or in the forks references either. ORB-74.
# The import stubs, generated from orbsdk's NID database (nids/). ORB-12. Not the module libc's
# library libc: -lc is orbsdk's libc.a, and a libc.so beside it would be found first.
#
# ⚠ AND NOT libfreetype EITHER, for the same reason one step further out: FreeType is a portlib now
# (ORB-89, decision-28) and its archive is portlibs/lib/libfreetype.a, so a libfreetype.so here would
# take -lfreetype from it exactly as libc.so would take -lc. Two different implementations of the same
# FT_* names — Sony's module exports 44 of them, the portlib defines all of them — decided by the
# order of the link line. The NID data stays in nids/libfreetype.yaml: it is a measurement, and
# excluding the stub is a statement about what the sysroot offers, not about what was measured.
# libSceFreeType is untouched; -lSceFreeType collides with nothing.
NIDS="${ORBSDK_ROOT}/nids"; [[ ${T} == orbis ]] || NIDS+="/${T}"
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${NIDS}" --out "${OUT}/usr/lib" \
  --llvm-bin "${ORBSDK_LLVM_BIN}" --exclude libc --exclude libfreetype || die "import stub generation failed"
for a in "${OUT}"/usr/lib/*.a; do
  [[ ! -e ${a%.a}.so ]] || die "$(basename "${a%.a}").so would take -l$(basename "${a%.a}" | sed 's/^lib//') from $(basename "${a}")"
done
if [[ -s ${PREFIX}/lib/libc++.a ]]; then
  cp "${PREFIX}"/lib/libc++.a "${PREFIX}"/lib/libc++abi.a "${PREFIX}"/lib/libunwind.a "${OUT}/usr/lib/"
  [[ -f ${PREFIX}/lib/libc++experimental.a ]] && cp "${PREFIX}/lib/libc++experimental.a" "${OUT}/usr/lib/"
  # The compiler's builtins (ORB-58): 128-bit arithmetic, the atomics and the soft float helpers, all
  # of which the compiler emits calls to and no C library has. compiler-rt installs it under the
  # platform's name; here it is one more library on the link line.
  cp "${PREFIX}"/lib/freebsd/libclang_rt.builtins-x86_64.a "${OUT}/usr/lib/"
fi
# The crt is freestanding — it needs the compiler and nothing from this sysroot — so it is built
# here, where the first pass can already produce it (runtime/crt, ORB-36, doc-19).
bash "${ORBSDK_ROOT}/runtime/crt/build.sh" "${ORBSDK_BUILD}/crt" >/dev/null || die "the crt did not build"
cp "${ORBSDK_BUILD}"/crt/*.o "${OUT}/usr/lib/"
cp "${ORBSDK_ROOT}/sysroot/ldscripts/${T}.ld" "${OUT}/usr/lib/ldscripts/"
# The PlayStation 5's crt imports Need_sceLibcInternal (doc-31, section 6). The whole stub on every link
# line would let Sony's C library answer for a function that ours does not have, so this one has that name only.
LINK_HASH=""; NEED_LIBC=""
if [[ ${T} == prospero ]]; then
  LINK_HASH=1; NEED_LIBC=" -lorbsdk-need-libc"
  printf '.globl Need_sceLibcInternal\n.type Need_sceLibcInternal,@object\n.data\nNeed_sceLibcInternal: .long 0\n.size Need_sceLibcInternal, 4\n' |
    "${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -x assembler -c - -o "${ORBSDK_BUILD}/need-libc.o" &&
  "${ORBSDK_LLVM_BIN}/ld.lld" -shared -m elf_x86_64 -soname libSceLibcInternal.so "${ORBSDK_BUILD}/need-libc.o" \
    -o "${OUT}/usr/lib/liborbsdk-need-libc.so" || die "the stub of Need_sceLibcInternal does not link"
fi
# What the libc does not do and the platform still needs: liborbis (ORB-40) and the surviving
# corrections (runtime/libc-fixes, ORB-19). The musl-era members of both are gone (ORB-58, doc-11).
for a in liborbis.a liborbis-compat.a; do
  [[ -s ${PREFIX}/lib/${a} ]] && cp "${PREFIX}/lib/${a}" "${OUT}/usr/lib/"
done
[[ -s ${PREFIX}/lib/liborbis.a ]] || MISSING+=("liborbis (scripts/build-runtimes.sh)")

# --- the link, described once for pkg-config and CMake -------------------------------------------
# -lm is in the link although a FreeBSD program has to ask for it: musl kept the math functions in
# libc, so every port that links here was written without it, and cosf is not a question a port
# should have to answer twice (ORB-58). It sits after libc++, which calls it, and before libc, which
# it calls; an archive member nothing references is not pulled in, so the cost is nothing.
# Archives every executable takes whole: none since the musl overlay left (ORB-57). ⚠ AND NOTHING
# READS THE VARIABLE IT IS WRITTEN INTO. orbsdk-config.cmake below still sets
# ORBSDK_SYSROOT_WHOLE_ARCHIVE, and no CMake file, script or port references it (ORB-64). It stays
# only because removing a name from a generated config file is an interface change for a consumer
# this tree cannot see; the day one is found, or the day it is certain there is none, delete both.
WHOLE=""
# ⚠ THE NAMES orbsdk OVERRIDES, AND WHY EACH ONE IS FORCED RATHER THAN LEFT TO THE ARCHIVE ORDER.
# Each is defined by liborbis-compat.a (runtime/libc-fixes) and by something later on the link line —
# the C library, libc++abi or libkernel. An archive member is pulled only for a name still undefined,
# and nothing in a program references these: the program calls open(), and open resolves from
# libkernel's import library without anyone asking for ours. -u puts the name in the undefined set
# before the archives are read, so the FIRST archive that defines it wins, which is ours.
#
# Why not --whole-archive: it defines every name in the archive whether or not the libc also defines
# it, which is a duplicate symbol rather than an override. scripts/build-runtimes.sh checks that the
# libc member behind each name below defines nothing else, so it can never be pulled in beside ours.
#
# Most lines are candidates for deletion in ORB-19, which measures whether this libc still needs them.
# The last is the opposite: a weak reference in the C library that nothing would pull in, so -u is
# what makes the allocator's page source reachable at all (ORB-59).
OVERRIDE=(
  abort __assert __assert_fail                # a diagnosis before SIGABRT, where fd 2 goes nowhere
  __abort_message abort_message               # ⚠ TWO underscores is the one libc++abi calls (ORB-64)
  __cxa_guard_acquire __cxa_guard_release __cxa_guard_abort  # libc++abi's false recursion report
  clock_gettime                              # see sysroot/headers/orbis_clock.h
  open open64 unlink rename stat lstat       # the kernel refuses relative paths (doc-6); lstat is EPERM
  timer_create timer_settime timer_gettime timer_getoverrun timer_delete  # SIGEV_THREAD
  pthread_create                             # a stack floor and a reportable overflow
  __orbsdk_pages_map                         # jemalloc's pages out of direct memory (ORB-59)
)
FORCE_PC=""; FORCE_CFG=""
for n in "${OVERRIDE[@]}"; do
  FORCE_PC+="-Wl,-u,${n} "; FORCE_CFG+="\$-Wl,-u,${n} "
done
FORCE_PC="${FORCE_PC% }"; FORCE_CFG="${FORCE_CFG% }"
# The same link as cmake/orbsdk.cmake, for a build that is not CMake: after the program's objects,
#   clang --target=x86_64-unknown-freebsd11 --sysroot=<sysroot> <objects> $(pkg-config --libs orbsdk)
cat > "${OUT}/usr/lib/pkgconfig/orbsdk.pc" <<EOF
prefix=\${pcfiledir}/../..
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: orbsdk
Description: PlayStation 4 runtime: liborbis, orbsdk's C++ runtime, libc, libkernel
Version: 0
Libs: -nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64 -Wl,--script=\${libdir}/ldscripts/${T}.ld -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr -Wl,--no-rosegment${LINK_HASH:+ -Wl,--hash-style=sysv} -Wl,-z,nodynamic-undefined-weak -L\${libdir} ${FORCE_PC} -lorbis-compat -lorbis -lc++ -lc++abi -lunwind -lm -lstdthreads -lc -lclang_rt.builtins-x86_64 -lkernel -Wl,--push-state,--as-needed -lSceRandom -lSceSysmodule -lSceSystemService -Wl,--pop-state${NEED_LIBC} \${libdir}/crt1.o
Cflags: -fPIC -funwind-tables ${ORBSDK_DEFS}
EOF
# A loadable module (.prx): crtlib.o instead of crt1.o, and -shared instead of -pie; a module carries
# its own copy of libc (ORB-42.3).
#
# ⚠ -shared IS THE ONE THAT MATTERS AND THIS IS THE SECOND OF THE TWO PLACES THAT SAY IT. The
# module link is written out twice - here, for a build that is not CMake, and in orbis-module.cfg
# below - and until ORB-62 both said -pie, so lld linked every .prx as a PIE executable and relaxed
# its thread-local accesses to local-exec. See the long note at link_cfg for the measurement. A
# change here that does not land in the other leaves half the builds broken, which is part of why
# the defect lasted this long. (cmake/orbsdk.cmake is not a third copy: it links through
# orbis-clang and so reads the config file.)
cat > "${OUT}/usr/lib/pkgconfig/orbsdk-module.pc" <<EOF
prefix=\${pcfiledir}/../..
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: orbsdk-module
Description: PlayStation 4 loadable module (.prx) on orbsdk
Version: 0
Libs: -nostdlib -fuse-ld=lld -shared -Wl,-Bsymbolic -Wl,--no-undefined -Wl,-m,elf_x86_64 -Wl,--script=\${libdir}/ldscripts/${T}.ld -Wl,-z,max-page-size=0x4000 -Wl,--eh-frame-hdr -Wl,--no-rosegment${LINK_HASH:+ -Wl,--hash-style=sysv} -Wl,-z,nodynamic-undefined-weak -L\${libdir} ${FORCE_PC} -lorbis-compat -lorbis -lc++ -lc++abi -lunwind -lm -lstdthreads -lc -lclang_rt.builtins-x86_64 -lkernel -Wl,--push-state,--as-needed -lSceRandom -lSceSysmodule -lSceSystemService -Wl,--pop-state \${libdir}/crtlib.o
Cflags: -fPIC -funwind-tables ${ORBSDK_DEFS}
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
if [[ ${T} == orbis ]]; then
  cp "${ORBSDK_ROOT}"/toolchain/{orbis-clang,orbis-pkg-config,orbis-cmake,orbis-create-fself,orbis-elf,orbis.ini} "${BIN}/"
else
  # The same drivers under this target's name. Its post-link driver is a file of its own (ORB-99).
  for f in orbis-clang orbis-pkg-config orbis-cmake orbis.ini; do
    sed -e "s/orbis-/${T}-/g; s/orbis\.ini/${T}.ini/g; s/PlayStation 4/PlayStation 5/g" \
        -e "s/-DCMAKE_TOOLCHAIN_FILE=/-DORBSDK_TARGET=${T} &/" "${ORBSDK_ROOT}/toolchain/${f}" > "${BIN}/${f/orbis/${T}}"
  done
  cp "${ORBSDK_ROOT}/toolchain/${T}-elf" "${BIN}/"
  chmod +x "${BIN}/${T}-"*
fi
ln -s "${T}-clang" "${BIN}/${T}-clang++"
ln -s "$(dirname "${ORBSDK_LLVM_BIN}")" "${BIN}/llvm"
# The predecessor SDK, linked into a checkout's build for ONE reader: orbis-create-fself above, the
# reference side of tests/orbis-elf/check.sh's byte comparison against create-fself (ORB-26). ⚠ Nothing
# builds or packages through it any more — PkgTool.Core is built from orbsdk's LibOrbisPkg fork into
# libexec/liborbispkg beside this link (ORB-79.3.2) — and no installed root has it.
mkdir -p "$(dirname "${OUT}")/libexec"; rm -f "$(dirname "${OUT}")/libexec/openorbis"
[[ ${T} != orbis ]] || ln -s "${ORBSDK_SDK}" "$(dirname "${OUT}")/libexec/openorbis"
# llvm-ar and llvm-objcopy take their mode from the name they are called by.
for t in ar ranlib strip nm objcopy; do ln -s "llvm/bin/llvm-${t}" "${BIN}/${T}-${t}"; done
rm -f "$(dirname "${OUT}")/share/orbsdk/cmake"; ln -s "${ORBSDK_ROOT}/cmake" "$(dirname "${OUT}")/share/orbsdk/cmake"
# share/orbsdk/tools is where bin/orbis-elf looks, so one wrapper serves a checkout and an installed
# root alike (ORB-26). The scripts inside resolve their own directory through realpath, so the
# symlink costs them nothing.
rm -f "$(dirname "${OUT}")/share/orbsdk/tools"; ln -s "${ORBSDK_ROOT}/tools" "$(dirname "${OUT}")/share/orbsdk/tools"
L='<CFGDIR>/../sysroot/usr/lib'
{
  echo "# orbsdk: target, sysroot and compile flags. Generated by scripts/build-sysroot.sh; ORB-13."
  echo "--target=x86_64-unknown-freebsd11"
  echo "--sysroot=<CFGDIR>/../sysroot"
  # ⚠ NO -D_BSD_SOURCE, AND DROPPING IT IN ORB-58 WAS A BEHAVIOUR CHANGE, NOT A TIDY-UP. FreeBSD
  # gates most of its surface on __BSD_VISIBLE and __POSIX_VISIBLE, but not all of it: <stdio.h>
  # reads _BSD_SOURCE to set _WITH_GETLINE and _WITH_DPRINTF, and <unwind.h> to expose
  # _Unwind_Backtrace's callback types. Measured on this sysroot (ORB-64): a file calling getline()
  # and dprintf() compiles with -D_BSD_SOURCE and fails with "call to undeclared function" without
  # it. A port that wants them asks with _WITH_GETLINE/_WITH_DPRINTF or _POSIX_C_SOURCE >= 200809,
  # which is what FreeBSD expects and what the macro is not.
  echo "-fPIC -funwind-tables ${ORBSDK_DEFS}"
  echo "# .init_array is clang's default for this triple already (doc-3); stated, not load-bearing."
  echo "-fuse-init-array"
  echo "# Driver options, which a \$-option cannot carry. -nostdlib: the link below is complete."
  echo "-nostdlib -fuse-ld=lld"
} > "${BIN}/${T}-common.cfg"
link_cfg() {  # $1: exe|module
  echo "@${T}-common.cfg"
  # ⚠ -pie FOR AN EXECUTABLE AND -shared FOR A MODULE, AND THIS IS NOT COSMETIC. It used to be
  # -pie in orbis-common.cfg for both, because orbis-clang takes -shared only as the flag that
  # SELECTS this config and removes it from the argv, so -shared never reached lld and every .prx
  # was linked as a PIE executable. lld then relaxed every thread-local access to local-exec,
  # because as far as it knew it was linking the program - so a loaded module's thread-locals
  # landed in the EXECUTABLE's static TLS block at offsets the module's own link had chosen, and
  # overwrote whatever the host kept there. That was ORB-62. Measured on one minimal module:
  #
  #                       -pie (before)   -shared -Bsymbolic (now)
  #   %fs: accesses              155             11   (all of them %fs:0x0, the thread pointer)
  #   __tls_get_addr calls         0            145
  #   R_X86_64_DTPMOD64            0              6
  #   R_X86_64_DTPOFF64            0              0   ⚠ 5 under a plain -shared; see -Bsymbolic below
  #   R_X86_64_TPOFF64             0              2
  #
  # and the instruction after the thread-pointer read tells the whole story: `leaq -0x38(%rax)`,
  # a baked-in offset, becomes `movl (%rax,%rcx)`, an offset the loader wrote. The symbols that
  # gain loader-filled relocations are exactly the ones ORB-62 caught being corrupted -
  # _ThreadRuneLocale, __thread_locale, __je_tsd_tls, __je_tsd_initialized.
  #
  # ⚠ AND NO -ftls-model ANYWHERE, which is what makes this cheap. The task expected a second set
  # of archives built global-dynamic, or the whole SDK built that way. Neither is needed: the
  # archives already carry relocatable TLS and it was the link that threw it away.
  #
  # ⚠ WHAT THIS DOES NOT SETTLE, STATED SO NOBODY READS IT AS SETTLED: jemalloc pins its tsd to
  # initial-exec on purpose, because __tls_get_addr typically allocates and would recurse into
  # malloc. __je_tsd_tls does get a TPOFF64 here - but only the ten sites in tsd_boot and
  # tsd_cleanup use it. Measured on a relinked snes9x: 203 __tls_get_addr call sites across 128
  # functions, 55 of them inside 15 allocator entry points, and malloc itself calls
  # __tls_get_addr@plt on every invocation. So the recursion question is live, and it turns on
  # whether libkernel's __tls_get_addr allocates. That cannot be read from anything here: the
  # sysroot has only the NID stub, whose whole body is `movabs $NID, %rax; ret`, and no decrypted
  # libkernel.sprx exists in this tree. It is a console question, and the console has answered it
  # if a module loads and a core runs.
  # ⚠ AND A MODULE LOSES ITS PT_INTERP, which is correct and had to be allowed for. A .prx used to
  # carry "/libexec/ld-elf.so.1" because the -pie link gave it one for free; lld writes no .interp
  # for -shared, and there is no flag to ask for one, because a shared object has no interpreter to
  # name. orbis-elf required exactly one and now accepts 0 or 1 for a module (orbis-elf.py, the note
  # at seg(PT_INTERP)); runtime/crt/check-elf.sh never looked at PT_INTERP at all, so nothing there
  # had to change. ORB-64.
  # ⚠ AND -Bsymbolic WITH IT, WHICH KEEPS THE CHANGE TO THE TLS AND NOTHING ELSE. A plain -shared
  # link also makes every symbol preemptible, and measured on the 2048 core that is 806 of the 906
  # names reached through a JUMP_SLOT or GLOB_DAT - malloc, free, calloc, memcpy, __cxa_throw,
  # __cxa_guard_*, the whole __je_* set: symbols THE MODULE ITSELF DEFINES, handed to the loader's
  # resolution order for it to pick a module for. Which one it would pick is not measured and does not
  # need to be, because a core is not asking to be interposed. -Bsymbolic binds them locally again:
  #
  #                       -pie      -shared   -shared -Bsymbolic
  #   %fs: accesses        174           11           11
  #   __tls_get_addr         0          163          163
  #   DTPMOD64               0            5            5
  #   TPOFF64                0            2            2
  #   JUMP_SLOT             97          759           98
  #   GLOB_DAT               3          162            3
  #   .prx size          1.12M        1.28M        1.23M
  #
  # so the TLS result is identical and everything else goes back to what the -pie link produced. The
  # four DTPOFF64 are resolved at link time instead, which is correct: a module-local offset is known.
  # ⚠ AND -Wl,--no-undefined FOR A MODULE, WHICH LOOKS WRONG ON A SHARED OBJECT AND IS NOT.
  # A shared object MAY carry undefined symbols, so the moment ORB-62 stopped linking a .prx as a PIE,
  # lld stopped refusing a module whose own symbols are missing - and nothing replaced that check.
  # ORB-60 measured the cost on 2026-09-23: of 138 libretro cores the sweep reported OK, 14 could not
  # resolve their own symbols. flycast was OK at 25 MiB with 48 of its naomi and network symbols
  # missing; mupen64plus_next was OK one symbol short. Both would have failed to load on hardware,
  # and RetroArch's ps4/orbis_gl_forward.c, whose maintenance procedure is to read ld.lld's
  # "undefined symbol:" lines and add the thunks they name, had had nothing to read since.
  #
  # It costs nothing real, because --no-undefined exempts WEAK undefined symbols: tests/g1-smoke's
  # g1mod links with it (its weak module_start/module_stop pair survives) and so does g1probe, which
  # imports a function and a data object from the eboot's export library through a generated stub.
  # A module that genuinely means to leave a symbol for its host declares it weak, which is the same
  # thing it would have to do under -pie.
  if [[ $1 == exe ]]; then echo "-pie"; else echo "-shared"; echo "\$-Wl,-Bsymbolic" && echo "\$-Wl,--no-undefined"; fi
  echo "# The rest of the link, after the inputs."
  # -l and -L go through -Wl. As options of clang's own they made its driver crash now and then: 8 of 120
  # links for the PlayStation 5, none of 120 with -Wl (LLVM 22.1.8, doc-33).
  echo "\$-Wl,-m,elf_x86_64 \$-Wl,--script=${L}/ldscripts/${T}.ld \$-Wl,-z,max-page-size=0x4000 \$-Wl,--eh-frame-hdr \$-Wl,--no-rosegment${LINK_HASH:+ \$-Wl,--hash-style=sysv} \$-Wl,-L${L}"
  # A weak reference nothing provides (the libc's _Block_copy) reads as 0 rather than becoming an
  # import orbis-elf cannot place. doc-21, ORB-26.
  echo "\$-Wl,-z,nodynamic-undefined-weak"
  echo "${FORCE_CFG} \$-Wl,-lorbis-compat \$-Wl,-lorbis \$-Wl,-lc++ \$-Wl,-lc++abi \$-Wl,-lunwind \$-Wl,-lm \$-Wl,-lstdthreads \$-Wl,-lc \$-Wl,-lclang_rt.builtins-x86_64 \$-Wl,-lkernel \$-Wl,--push-state,--as-needed \$-Wl,-lSceRandom \$-Wl,-lSceSysmodule \$-Wl,-lSceSystemService \$-Wl,--pop-state"
  [[ $1 != exe || -z ${NEED_LIBC} ]] || echo "\$-Wl,${NEED_LIBC# }"
  if [[ $1 == exe ]]; then echo "\$${L}/crt1.o"; else echo "\$${L}/crtlib.o"; fi
}
for k in exe module; do
  what="an executable"; [[ ${k} == module ]] && what="a loadable module (.prx)"
  { echo "# orbsdk: ${what} link. Generated by scripts/build-sysroot.sh; ORB-13."; link_cfg "${k}"; } > "${BIN}/${T}-${k}.cfg"
  printf '# orbsdk: C++. Generated by scripts/build-sysroot.sh; ORB-13.\n@%s-%s.cfg\n-include orbis_prefix.h\n' "${T}" "${k}" > "${BIN}/${T}-${k}++.cfg"
done

# --- provenance: what the sysroot takes from where (ORB-37) -----------------------------------------
OO_VER="$(grep -m1 -oE 'v[0-9]+\.[0-9]+\.[0-9]+' "${ORBSDK_SDK}/CHANGELOG.md" 2>/dev/null || echo unknown)"
# ⚠ THREE PROJECTS, THREE LICENCES, and until 2026-09-23 this file put them in one row and called all of
# it GPL-3.0 — a false licence statement against our own interest, since it extended the OpenOrbis
# toolchain's terms over headers that are the FreeType project's and stb's. Only include/orbis is
# GPL-3.0 here (ORB-79.2 removes it).
#
# ⚠ AND THE FREETYPE ROW IS GONE BECAUSE THE HEADERS ARE: they were the one obligation this notice
# stated honestly and could not meet, since their licence requires a LICENSE.TXT that neither tree
# carries. FreeType is ports/freetype.recipe now and stages all three licence files itself, so the
# obligation is met by construction rather than by a row admitting it is not (ORB-89, decision-28).
#
# ⚠ AND THE SDK'S OWN VERSION IS TWO ANSWERS, so the notice carries both rather than choosing. Its
# CHANGELOG's newest entry is v0.5.2, dated December 2021, and the tree has no version file; orbsdk was
# built against the toolchain-llvm-18.tar.gz release, which this project records as v0.5.4
# (runtime/libc-fixes/NOTICE.md, abi/measure/openorbis-v0.5.4-filelist.txt). Printing only the CHANGELOG
# value would name a grant two releases older than the files actually here. See ORB-66.
cat > "${OUT}/NOTICE.md" <<NOTICE
# Where this sysroot comes from

Assembled by orbsdk's scripts/build-sysroot.sh.

| path | from | licence |
|---|---|---|
| usr/include, highest layer | orbsdk sysroot/headers (orbsdk's own headers) | orbsdk (MIT / BSD-2-Clause) |
| usr/include, second layer | orbsdk runtime/liborbis/include | MIT |
| usr/include, third layer | FreeBSD stable/11 at ${reldate:+__FreeBSD_version ${reldate}, }$(awk -F': *' '/^commit:/{print substr($2,1,12); exit}' "${ORBSDK_ROOT}/freebsd.lock"), with orbsdk's patches (sysroot/patches/freebsd) | BSD (each file's own header) |
| usr/include/orbis | the OpenOrbis PS4 Toolchain, include/orbis — release toolchain-llvm-18.tar.gz, recorded by orbsdk as v0.5.4; the tree's own CHANGELOG stops at ${OO_VER}. ⚠ A SUBSET: ${orbis_n} of that tree's ${ORBIS_AVAILABLE} headers, listed in orbsdk's sysroot/orbis-headers.txt — 13 are included by name and 15 are reached only from those 13 (ORB-92). ORB-79.2 replaces them | the OpenOrbis toolchain's terms (its LICENSE, GPL-3.0) |
| usr/include/stb | stb, as redistributed in that toolchain's include/ | public domain, or MIT at the user's option — each file states its own terms inline |
| usr/include/c++/v1, usr/lib/libc++.a, libc++abi.a, libc++experimental.a, libunwind.a, libclang_rt.builtins-x86_64.a | LLVM ${ORBSDK_LLVM_VERSION}, built by orbsdk | Apache-2.0 WITH LLVM-exception |
| usr/lib/libc.a, libm.a, libstdthreads.a | FreeBSD stable/11 lib/libc, lib/msun and lib/libstdthreads, built by orbsdk (runtime/libc) | BSD (each file's own header) |
| usr/lib/lib*.so (import stubs) | generated from orbsdk nids/ (doc-18) | BSD-2-Clause |
| usr/lib/crt1.o, crtlib.o | orbsdk runtime/crt (doc-19) | BSD-2-Clause |
| usr/lib/liborbis.a | orbsdk runtime/liborbis | MIT |
| usr/lib/liborbis-compat.a | orbsdk runtime/libc-fixes | MIT / BSD-2-Clause (each file's own header) |
| usr/lib/cmake, usr/lib/ldscripts, usr/lib/pkgconfig; empty libdl.a, libpthread.a, librt.a | orbsdk scripts/build-sysroot.sh and sysroot/ | orbsdk (MIT / BSD-2-Clause) |
| sce_module | orbsdk runtime/sce-module | BSD-2-Clause |
NOTICE
if [[ ${T} != orbis ]]; then
  # Nothing here comes from OpenOrbis, nor do liborbis's own headers.
  sed -i.bak -E '/^\| usr\/(include\/(orbis|stb) |include, second layer)/d; s/nids\/ \(doc-18\)/nids\/prospero (doc-30)/' "${OUT}/NOTICE.md"
  rm "${OUT}/NOTICE.md.bak"
  printf '| usr/include/%s | [orbabi](https://github.com/orbkit-dev/orbabi) at %s, generated from measurements of the console (decision-32) | Unlicense; the descriptions marked FreeBSD are under usr/include/%s/LICENSE-FreeBSD |\n' \
    "${T}" "${ORBSDK_ORBABI_COMMIT}" "${T}" >> "${OUT}/NOTICE.md"
fi

for f in "${OUT}"/usr/lib/*; do
  f="$(basename "${f}")"
  [[ ${f} == *.so ]] || grep -qE "(^|[ /])${f//+/\\+}[ ,;]" "${OUT}/NOTICE.md" || die "NOTICE.md has no row for usr/lib/${f}"
done

# The ABI stamp: usr/include and usr/lib, by path and content. Portlibs record it (decision-17), and
# scripts/abi-stamp.py is the one definition so that a test cannot drift from the build.
#
# ⚠ It covers usr/lib since ORB-90, and that half was missing for a reason worth remembering: the
# headers-only stamp could not see which library a `-l` name resolves to. Dropping the libfreetype.so
# stub in ORB-89 took usr/lib from 509 libraries to 508 and the stamp did not move.
#
# ⚠ So the stamp now differs between pass one and pass four of the cycle described at the top of this
# file, because pass one runs before there is a libc.a to copy. That is honest rather than a
# regression: a sysroot with no C library is not the one a portlib was built on.
ABI="$(python3 "${ORBSDK_ROOT}/scripts/abi-stamp.py" "${OUT}")" || die "the ABI stamp could not be computed"
printf 'set(ORBSDK_SYSROOT_ABI "%s")\n' "${ABI}" >> "${OUT}/usr/lib/cmake/orbsdk/orbsdk-config.cmake"
printf '%s\n' "${ABI}" > "${OUT}/.orbsdk-abi"
: > "${OUT}/.orbsdk-sysroot"
# What fails below leaves a sysroot that nothing accepts.
trap 'rc=$?; (( rc == 0 )) || rm -f "${OUT}/.orbsdk-sysroot"' EXIT

# --- what a package ships in sce_module/ (ORB-79.4) -----------------------------------------------
#
# Not a library to link against: a module the loader insists on finding in /app0/sce_module, measured in
# ORB-79.1 (doc-12). ⚠ AFTER the marker above, and that ordering is load-bearing: unlike the crt this is
# not freestanding of the sysroot — it needs orbis.ld, crtlib.o, the driver and libkernel's import stub —
# and its own prerequisite check reads .orbsdk-sysroot, so running it earlier skips it every time with a
# note that looks like a missing prerequisite rather than a script ordered wrong. Skipped rather than
# fatal, like everything else here (doc-10's three passes).
if ! log="$(bash "${ORBSDK_ROOT}/runtime/sce-module/build.sh" "${OUT}/sce_module" 2>&1)"; then
  (( ! FINAL )) || die "sce_module does not build: ${log}"
  MISSING+=("sce_module/libc.prx (runtime/sce-module/build.sh)")
fi

# --- prove the headers are the kernel's ---------------------------------------------------------------
printf '#include <sys/types.h>\n#include <signal.h>\n_Static_assert(sizeof(mode_t) == 2, "mode_t is not the kernel'"'"'s");\n_Static_assert(SIGUSR1 == 30, "signal.h is not orbsdk'"'"'s");\n' > "${OUT}/.probe.c"
"${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 --sysroot="${OUT}" ${ORBSDK_DEFS} \
  -fsyntax-only "${OUT}/.probe.c" || die "the assembled sysroot does not have the kernel's struct stat and signals"
rm -f "${OUT}/.probe.c"
if [[ ${T} == prospero ]]; then  # doc-34; the PlayStation 4's table has abi/check.sh
  "${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 --sysroot="${OUT}" ${ORBSDK_DEFS} -DPROSPERO_ABI_CHECK_HEADERS \
    -std=c11 -fsyntax-only "${ORBSDK_ROOT}/abi/prospero_abi.h" || die "the assembled sysroot is not what was measured on the PlayStation 5"
fi
printf 'ok       %s: %s headers, %s libraries, ABI %s\n' "${OUT}" \
  "$(find "${OUT}/usr/include" -type f | wc -l | tr -d ' ')" "$(find "${OUT}/usr/lib" -type f | wc -l | tr -d ' ')" "${ABI}"
# A pass of the cycle above, named so that the next step is obvious rather than a link error.
for m in "${MISSING[@]:-}"; do
  [[ -n ${m} ]] || continue
  if [[ ${m} == *"(ORB-"* ]]; then printf 'note     this sysroot has no %s; %s does not have it yet\n' "${m}" "${T}"
  elif (( FINAL )); then die "this sysroot has no ${m}"
  else printf 'note     this sysroot has no %s; run it, then this script again\n' "${m}"; fi
done
exit 0

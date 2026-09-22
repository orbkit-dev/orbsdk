#!/usr/bin/env bash
# Build, package and (optionally) deploy the G1 smoke test. See ORB-1.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# The link line is what is under test, so it is written here rather than inherited from the kit's
# CMake toolchain file. One difference from that file and only one: the C++ runtime is ours, from
# scripts/build-runtimes.sh, instead of the prebuilt libc++ 11 in the SDK.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
PREFIX="${ORBSDK_PREFIX}"
OUT="${HERE}/build"

TITLE_ID="${TITLE_ID:-ORBS00007}"
DEPLOY=0
WITHOUT=()
NO_TRANSITIONAL=0
NO_SIGNAL=0
DEFINES=()
LABEL=""
CRT_DEFINES=()
BIGHEAP=0

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --host)   shift; HOST="${1:?--host needs an address}" ;;
    --without) shift; WITHOUT+=("${1:?--without needs an archive member, e.g. orbis_cv_fix.o}") ;;
    --define)  shift; DEFINES+=("-D${1:?--define needs NAME or NAME=VALUE}") ;;
    --no-transitional) NO_TRANSITIONAL=1 ;;
    --no-signal) NO_SIGNAL=1 ;;
    --sysroot) ;;  # accepted for old command lines; the sysroot is the only way now
    --label)   shift; LABEL="${1:?--label needs text}" ;;
    --crt-define) shift; CRT_DEFINES+=("-D${1:?--crt-define needs a knob, e.g. ORBSDK_CRT_NO_LIBC_PARAM}") ;;
    --bigheap) BIGHEAP=1 ;;
    --tag)     shift; TAG="${1:?--tag needs text}" ;;
    -h|--help) printf 'usage: build.sh [--deploy] [--host <ip>] [--without <overlay-member.o>]... [--crt-define KNOB]... [--bigheap]\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done


[[ -x ${ORBSDK_LLVM_BIN}/clang++ ]]        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
[[ -s ${PREFIX}/lib/libc++.a ]] || incomplete "no runtimes; run scripts/build-runtimes.sh"
[[ -e ${ORBSDK_SDK}/link.x ]]         || incomplete "no SDK at ${ORBSDK_SDK}"

mkdir -p "${OUT}"
TRIPLE="x86_64-unknown-freebsd11"

# Built through the assembled sysroot, with no include or library path of its own (ORB-11, ORB-39).
# The overlay, replacements and runtimes all come from usr/lib.
SR="${ORBSDK_SYSROOT}"
[[ -f ${SR}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
CXXFLAGS=("--target=${TRIPLE}" --sysroot="${SR}" -std=c++20 -O2 -fPIC -funwind-tables
          -D__PS4__ -DPS4 -D__ORBIS__ -D_BSD_SOURCE=1)
# --whole-archive on the overlay because nothing references an interposer; -lc last or __mmap is a
# duplicate symbol.
LDFLAGS=("--target=${TRIPLE}" --sysroot="${SR}" -nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64
         -Wl,--script="${SR}/usr/lib/ldscripts/orbis.ld" -Wl,-z,max-page-size=0x4000
         -Wl,--eh-frame-hdr -Wl,--no-rosegment -L"${SR}/usr/lib")
mapfile -t LIBC16 < <(find "${SR}/usr/lib/libc16" -name 'libc16_*.o' | sort)
LIBDIR="${SR}/usr/lib"; OVERLAY_SRC="${SR}/usr/lib/liborbis-compat.a"; CRT1="${SR}/usr/lib/crt1.o"

# --- the overlay, optionally with members removed ------------------------------
#
# --without is the negative control for ORB-1 criteria 5-7. The overlay is linked --whole-archive,
# so its members are pulled in FIRST and a symbol they define is never looked for in libc++.a — the
# libc++ member that also defines it is simply never extracted. A run with the overlay complete
# therefore tests the overlay's implementation, not ours, and proves nothing about whether the
# overlay's version can be deleted. Dropping the member is the only way to make the question real.
OVERLAY="${OVERLAY_SRC}"
VARIANT="overlay complete"
if (( ${#WITHOUT[@]} )); then
  OVERLAY="${OUT}/liborbis-compat-trimmed.a"
  rm -f "${OVERLAY}"
  stage="$(mktemp -d)"; ( cd "${stage}" && "${ORBSDK_LLVM_BIN}/llvm-ar" x "${OVERLAY_SRC}" )
  for w in "${WITHOUT[@]}"; do
    # The sysroot's libc-fixes have no orbis_stat.o or orbis_cv_fix.o (ORB-39).
    [[ ${w} == orbis_stat.o || ${w} == orbis_cv_fix.o ]] && continue
    [[ -e ${stage}/${w} ]] || die "the overlay has no member ${w}; see: llvm-ar t ${OVERLAY_SRC}"
    rm -f "${stage}/${w}"
  done
  "${ORBSDK_LLVM_BIN}/llvm-ar" rcs "${OVERLAY}" "${stage}"/*.o
  rm -rf "${stage}"
  VARIANT="without ${WITHOUT[*]}"
fi
# The sysroot's libc-fixes have no orbis_stat.o, so lstat, fstatat and stat's path anchoring come
# from the transitional archive, as in cmake/orbsdk.cmake (doc-6). --no-transitional is the negative
# control: without it those checks must fail.
if (( NO_TRANSITIONAL )); then
  VARIANT="${VARIANT}, NO transitional"
else
  TRANS="${LIBDIR}/liborbsdk-transitional.a"
  [[ -s ${TRANS} ]] || incomplete "no ${TRANS}; run scripts/build-runtimes.sh"
  OVERLAY="${OVERLAY} ${TRANS}"
fi

# The libc.a members that compiled Linux's signal values in are replaced (ORB-34).
if (( NO_SIGNAL )); then
  VARIANT="${VARIANT}, NO signal replacements"
else
  SIG="${LIBDIR}/liborbsdk-signal.a"
  [[ -s ${SIG} ]] || incomplete "no ${SIG}; run scripts/build-runtimes.sh"
  OVERLAY="${OVERLAY} ${SIG}"
fi

# ORB-36 AC4 probes: a crt1 built with a knob from runtime/crt/crt1.c, and the libc heap settings.
if (( ${#CRT_DEFINES[@]} )); then
  "${ORBSDK_ROOT}/runtime/crt/build.sh" "${OUT}/crt-variant" "${CRT_DEFINES[@]}" || die "the crt variant did not build"
  CRT1="${OUT}/crt-variant/crt1.o"
  VARIANT="${VARIANT}, crt ${CRT_DEFINES[*]}"
fi
HEAPARGS=()
if (( BIGHEAP )); then
  HEAPARGS=(-Wl,-u,sceLibcHeapSize -Wl,-u,sceLibcHeapExtendedAlloc)
  VARIANT="${VARIANT}, bigheap"
fi

[[ -n ${LABEL} ]] && VARIANT="${LABEL}; ${VARIANT}"

printf 'llvm     %s\n' "${ORBSDK_LLVM_VERSION}"
printf 'variant  %s\n' "${VARIANT}"
printf 'title    %s\n' "${TITLE_ID}"
printf 'runtimes %s\n' "${PREFIX}/lib"
printf 'sysroot  %s\n' "${ORBSDK_SYSROOT}"

"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" -DG1_VARIANT="\"${VARIANT}\"" \
  -c "${HERE}/main.cpp" -o "${OUT}/main.o" || die "compile failed"
"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" \
  -c "${HERE}/measure_structs.cpp" -o "${OUT}/measure_structs.o" || die "compile failed"

"${ORBSDK_LLVM_BIN}/clang++" "${LDFLAGS[@]}" "${OUT}/main.o" "${OUT}/measure_structs.o" \
  -Wl,--whole-archive ${OVERLAY} -Wl,--no-whole-archive \
  "${LIBC16[@]}" \
  "${LIBDIR}/liborbis.a" \
  "${LIBDIR}/libc++.a" "${LIBDIR}/libc++abi.a" "${LIBDIR}/libunwind.a" \
  -lc -lkernel -Wl,--push-state,--as-needed -lSceRandom -lSceSysmodule -Wl,--pop-state "${CRT1}" \
  "${HEAPARGS[@]}" -Wl,--why-extract="${OUT}/why-extract.txt" \
  -o "${OUT}/g1smoke.elf" || die "link failed"
# No 16-bit wchar_t member of the SDK's libc.a in the program (ORB-42.2).
"${ORBSDK_ROOT}/tools/check-wchar-link.sh" "${OUT}/why-extract.txt" >/dev/null || die "a 16-bit wchar_t libc.a member was linked; see ${OUT}/why-extract.txt"

# ⚠ Prove our libc++ is the one that got linked, not the SDK's. A link that silently resolved
# std:: symbols from -lc++ would produce a working binary that tests nothing.
if "${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${OUT}/g1smoke.elf" 2>/dev/null | grep -q '__cxa_throw'; then
  die "the C++ ABI is still undefined in the executable; libc++abi did not link"
fi
printf 'ok       linked %s\n' "$(du -h "${OUT}/g1smoke.elf" | cut -f1)"
"${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${OUT}/g1smoke.elf" || die "the executable breaks the crt contract (ORB-36)"

# --- eboot -------------------------------------------------------------------
# orbis-create-fself points create-fself at the sysroot's import stubs (ORB-12).
FSELF="${ORBSDK_BIN}/orbis-create-fself"
[[ -x ${FSELF} ]] || incomplete "no ${FSELF}; run scripts/build-sysroot.sh"

"${FSELF}" \
  -in="${OUT}/g1smoke.elf" -out="${OUT}/g1smoke.oelf" \
  --eboot "${OUT}/eboot.bin" --paid 0x3800000000000011 >/dev/null || die "create-fself failed"
[[ -s ${OUT}/eboot.bin ]] || die "create-fself produced no eboot.bin"
printf 'ok       eboot %s\n' "$(du -h "${OUT}/eboot.bin" | cut -f1)"

# --- a loadable module, packaged beside the eboot (ORB-42.3) -------------------
# Linked with orbsdk-module.pc and fself'd with --lib; main.cpp loads it from /app0.
PC=(env PKG_CONFIG_LIBDIR="${SR}/usr/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR= pkg-config)
read -r -a MODCFLAGS <<<"--target=${TRIPLE} --sysroot=${SR} -O2 $("${PC[@]}" --cflags orbsdk-module)"
read -r -a MODLIBS <<<"--target=${TRIPLE} --sysroot=${SR} $("${PC[@]}" --libs orbsdk-module)"
"${ORBSDK_LLVM_BIN}/clang" "${MODCFLAGS[@]}" -c "${HERE}/module/g1mod.c" -o "${OUT}/g1mod.o" || die "module compile failed"
"${ORBSDK_LLVM_BIN}/clang++" "${MODCFLAGS[@]}" -std=c++17 -include orbis_prefix.h -c "${HERE}/module/g1modxx.cpp" -o "${OUT}/g1modxx.o" \
  || die "module compile failed"
"${ORBSDK_LLVM_BIN}/clang++" "${OUT}/g1mod.o" "${OUT}/g1modxx.o" "${MODLIBS[@]}" -o "${OUT}/g1mod.elf" 2>&1 \
  | grep -v 'cannot find entry symbol _start' || true
[[ -s ${OUT}/g1mod.elf ]] || die "module link failed"
"${ORBSDK_ROOT}/runtime/crt/check-elf.sh" module "${OUT}/g1mod.elf" || die "the module breaks the crt contract (ORB-36)"
( cd "${OUT}" && "${FSELF}" -in=g1mod.elf -out=g1mod.oelf --lib=g1mod.prx \
    --paid 0x3800000000000011 >/dev/null ) || die "create-fself --lib failed"
[[ -s ${OUT}/g1mod.prx ]] || die "create-fself produced no g1mod.prx"
printf 'ok       module g1mod.prx %s\n' "$(du -h "${OUT}/g1mod.prx" | cut -f1)"

# --- package -----------------------------------------------------------------
MAKEPKG="${ORBSDK_ROOT}/tools/make-pkg.sh"
[[ -x ${MAKEPKG} ]] || incomplete "no make-pkg.sh at ${MAKEPKG}"

# ⚠ Take the path make-pkg REPORTS rather than globbing. The directory holds two entries — the real
# IV0000-..._00-....pkg and a <TITLE_ID>.pkg symlink to it — so `find | head -1` returns whichever
# the filesystem lists first, and `du -h` on the symlink prints 0B, which reads exactly like a
# failed build in the log.
pkgline="$("${MAKEPKG}" --eboot "${OUT}/eboot.bin" --out-dir "${OUT}" \
             --title-id "${TITLE_ID}" --title "orbsdk G1 smoke" --extra "${OUT}/g1mod.prx:g1mod.prx" | tee /dev/stderr | grep '^pkg: ')" \
  || die "make-pkg failed"
PKG="$(sed -n 's/^pkg: \(.*\) (.*)$/\1/p' <<<"${pkgline}")"
[[ -n ${PKG} && -s ${PKG} ]] || die "make-pkg reported no usable package: ${pkgline:-<no output>}"
printf 'ok       pkg %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }

# The console file must say which build it is: <what>-<tag>-<HHMM>-<date>.pkg. See doc-4.
TAG_SLUG="$(printf '%s' "${TAG:-${LABEL:-build}}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "g1smoke-${TITLE_ID}-${TAG_SLUG}" --host "${ORBSDK_CONSOLE}" \
  || die "deploy failed"

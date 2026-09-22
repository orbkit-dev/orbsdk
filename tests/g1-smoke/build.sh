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
OUT="${HERE}/build"

TITLE_ID="${TITLE_ID:-ORBS00007}"
DEPLOY=0
DEFINES=()
LABEL=""

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --host)   shift; HOST="${1:?--host needs an address}" ;;
    --define)  shift; DEFINES+=("-D${1:?--define needs NAME or NAME=VALUE}") ;;
    --sysroot) ;;  # accepted for old command lines; the sysroot is the only way now
    --label)   shift; LABEL="${1:?--label needs text}" ;;
    --tag)     shift; TAG="${1:?--tag needs text}" ;;
    -h|--help) printf 'usage: build.sh [--deploy] [--host <ip>] [--define NAME[=VALUE]]... [--label <text>] [--tag <text>]\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done


[[ -x ${ORBSDK_LLVM_BIN}/clang++ ]]        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
[[ -s ${ORBSDK_SYSROOT}/usr/lib/libc++.a ]] || incomplete "no runtimes in the sysroot; run scripts/build-runtimes.sh and build-sysroot.sh"

mkdir -p "${OUT}"
TRIPLE="x86_64-unknown-freebsd11"

# Built through the assembled sysroot, with no include or library path of its own (ORB-11, ORB-39).
# The overlay, replacements and runtimes all come from usr/lib.
SR="${ORBSDK_SYSROOT}"
[[ -f ${SR}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
CXXFLAGS=("--target=${TRIPLE}" --sysroot="${SR}" -std=c++20 -O2 -fPIC -funwind-tables
          -D__PS4__ -DPS4 -D__ORBIS__)
# ⚠ THE LINK IS NOT WRITTEN HERE ANY MORE. It was, while the overlay needed --whole-archive and the
# renamed libc16 objects had to be named one by one; both went with musl (ORB-58). What is left is
# exactly the link every orbsdk program gets, so the test reads it from the sysroot rather than
# keeping a second copy that can drift — orbsdk.pc, the same file the module half below uses.
PC=(env PKG_CONFIG_LIBDIR="${SR}/usr/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR= pkg-config)
read -r -a EXELIBS <<<"--target=${TRIPLE} --sysroot=${SR} $("${PC[@]}" --libs orbsdk)"
VARIANT="the sysroot's link"

[[ -n ${LABEL} ]] && VARIANT="${LABEL}; ${VARIANT}"

printf 'llvm     %s\n' "${ORBSDK_LLVM_VERSION}"
printf 'variant  %s\n' "${VARIANT}"
printf 'title    %s\n' "${TITLE_ID}"
printf 'runtimes %s\n' "${ORBSDK_SYSROOT}/usr/lib"
printf 'sysroot  %s\n' "${ORBSDK_SYSROOT}"

"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" -DG1_VARIANT="\"${VARIANT}\"" \
  -c "${HERE}/main.cpp" -o "${OUT}/main.o" || die "compile failed"
"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" \
  -c "${HERE}/measure_structs.cpp" -o "${OUT}/measure_structs.o" || die "compile failed"

"${ORBSDK_LLVM_BIN}/clang++" "${OUT}/main.o" "${OUT}/measure_structs.o" "${EXELIBS[@]}" \
  -Wl,--why-extract="${OUT}/why-extract.txt" -o "${OUT}/g1smoke.elf" || die "link failed"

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

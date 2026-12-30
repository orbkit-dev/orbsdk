#!/usr/bin/env bash
# Build, package and (optionally) deploy the G1 smoke test. See ORB-1.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# ⚠ THE LINK LINE IS NO LONGER WRITTEN HERE - see the note at the exe link below. It is read from
# the sysroot's pkg-config files, so this test links exactly what every orbsdk program links and
# cannot drift from it. (It was written out by hand while the overlay needed --whole-archive and the
# kit's CMake toolchain file was the alternative; both are gone, ORB-41 and ORB-58.)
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
# keeping a second copy that can drift — orbsdk.pc here, and orbsdk-module.pc for the module half
# below, which is a SEPARATE generated file with its own link (-shared -Bsymbolic, crtlib.o).
PC=(env PKG_CONFIG_LIBDIR="${SR}/usr/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR= pkg-config)
read -r -a EXELIBS <<<"--target=${TRIPLE} --sysroot=${SR} $("${PC[@]}" --libs orbsdk)"
VARIANT="the sysroot's link"

[[ -n ${LABEL} ]] && VARIANT="${LABEL}; ${VARIANT}"

# --- the provenance stamp, computed BEFORE the compile so the program can carry it (ORB-91) --------
#
# ⚠ THIS USED TO BE COMPUTED AT DEPLOY TIME, two hundred lines below, and that is why attributing a
# console run to a build was archaeology: the klog named neither the commit nor the package, so a later
# session had to bracket run times against commit times and match probe sets. It worked once and it is
# not a method — two runs from one commit are indistinguishable by it.
#
# So the name's identifying part is made here, once, and used twice: compiled into the program and
# handed to deploy.sh below.
#
# ⚠⚠ NO CLOCK READING GOES INTO THE COMPILE. Not the time, not the date, not an epoch. ORB-37 requires
# g1smoke.elf and eboot.bin built from the installed SDK to be byte-identical to the same program built
# from this checkout, and tests/sdk/check.sh:107 cmp's exactly those files — so a compiled-in HHMM
# fails that test whenever the two sequential builds happen to cross a minute, which is an intermittent
# failure and the worst kind. The commit is safe because it is a property of the tree, not of when the
# build ran: two builds of one tree produce the same string.
#
# The HHMM and the date therefore live only in the console FILENAME, where they distinguish uploads.
# Two deploys of one binary get two filenames and one stamp, which is right: attribution wants the
# build, not the upload.
PKG_STEM="g1smoke-${TITLE_ID}-$(printf '%s' "${TAG:-${LABEL:-build}}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')"
# ⚠ --dirty is not decoration. A research branch is usually dirty, and a stamp naming a clean commit
# that is not what ran is worse than no stamp: it would make a wrong attribution confident instead of
# absent. An installed SDK is not a git checkout, so a failure here is "unknown", never fatal.
COMMIT="$(git -C "${ORBSDK_ROOT}" describe --always --dirty 2>/dev/null || echo unknown)"

printf 'llvm     %s\n' "${ORBSDK_LLVM_VERSION}"
printf 'variant  %s\n' "${VARIANT}"
printf 'title    %s\n' "${TITLE_ID}"
printf 'commit   %s\n' "${COMMIT}"
printf 'package  %s (the console file adds -HHMM-YYYYMMDD.pkg at deploy)\n' "${PKG_STEM}"
printf 'runtimes %s\n' "${ORBSDK_SYSROOT}/usr/lib"
printf 'sysroot  %s\n' "${ORBSDK_SYSROOT}"

"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" -DG1_VARIANT="\"${VARIANT}\"" \
  -DG1_COMMIT="\"${COMMIT}\"" -DG1_PKG_NAME="\"${PKG_STEM}\"" -DG1_TITLE_ID="\"${TITLE_ID}\"" \
  -c "${HERE}/main.cpp" -o "${OUT}/main.o" || die "compile failed"
"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" \
  -c "${HERE}/measure_structs.cpp" -o "${OUT}/measure_structs.o" || die "compile failed"
# ORB-88: the same 0xAA technique pointed at Sony's own structures rather than the kernel's.
"${ORBSDK_LLVM_BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" \
  -c "${HERE}/measure_sce.cpp" -o "${OUT}/measure_sce.o" || die "compile failed"
# hostexports.c is what the eboot publishes to g1probe.prx (ORB-26 AC6). It goes on the link line as
# an object file so lld cannot drop symbols nothing in the program references.
"${ORBSDK_LLVM_BIN}/clang" "${CXXFLAGS[@]/-std=c++20/-std=c11}" "${DEFINES[@]}" \
  -c "${HERE}/hostexports.c" -o "${OUT}/hostexports.o" || die "compile failed"

"${ORBSDK_LLVM_BIN}/clang++" "${OUT}/main.o" "${OUT}/measure_structs.o" "${OUT}/measure_sce.o" "${OUT}/hostexports.o" "${EXELIBS[@]}" \
  -lScePad -lSceUserService -lSceVideoOut -lSceKeyboard -lSceSysmodule -lSceImeDialog \
  -Wl,--why-extract="${OUT}/why-extract.txt" -o "${OUT}/g1smoke.elf" || die "link failed"

# ⚠ Prove our libc++ is the one that got linked, not the SDK's. A link that silently resolved
# std:: symbols from -lc++ would produce a working binary that tests nothing.
if "${ORBSDK_LLVM_BIN}/llvm-nm" --undefined-only "${OUT}/g1smoke.elf" 2>/dev/null | grep -q '__cxa_throw'; then
  die "the C++ ABI is still undefined in the executable; libc++abi did not link"
fi
printf 'ok       linked %s\n' "$(du -h "${OUT}/g1smoke.elf" | cut -f1)"
"${ORBSDK_ROOT}/runtime/crt/check-elf.sh" exe "${OUT}/g1smoke.elf" || die "the executable breaks the crt contract (ORB-36)"

# --- eboot -------------------------------------------------------------------
# orbis-elf reads each import's library and module out of orbsdk's NID database (ORB-26, ORB-12).
FSELF="${ORBSDK_BIN}/orbis-elf"
[[ -x ${FSELF} ]] || incomplete "no ${FSELF}; run scripts/build-sysroot.sh"

# The export library is the only part of this eboot the console has never been asked to load: until
# ORB-26 an executable published nothing (doc-22 section 4), so if the loader objects to
# DT_SCE_EXPORT_LIB in an ET_SCE_EXEC_ASLR image the first symptom is this eboot not starting at all.
# --emit-import-db writes what it published as a one-module database, which is what generates the stub
# and what names the module on the importing side; orbis-elf refuses a --export the image does not
# define, so a link change that dropped hostexports.o fails here rather than on the console.
"${FSELF}" build "${OUT}/g1smoke.elf" \
  --oelf "${OUT}/g1smoke.oelf" \
  --eboot "${OUT}/eboot.bin" --paid 0x3800000000000011 \
  --lib-name libg1smokehost --export-list "${HERE}/eboot-exports.txt" \
  --emit-import-db "${OUT}/hostdb" >/dev/null || die "orbis-elf failed"
[[ -s ${OUT}/eboot.bin ]] || die "orbis-elf produced no eboot.bin"
[[ -s ${OUT}/hostdb/g1smoke.yaml ]] || die "orbis-elf wrote no import database for the eboot's exports"
printf 'ok       eboot %s, publishing library libg1smokehost\n' "$(du -h "${OUT}/eboot.bin" | cut -f1)"

# The stub g1probe.prx links against, generated from that database by the same generator that makes
# the 509 Sony ones (ORB-12), so the NIDs on both sides come from one list of names.
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${OUT}/hostdb" --out "${OUT}/hoststub" \
  --llvm-bin "${ORBSDK_LLVM_BIN}" >/dev/null || die "the export stub could not be generated"
# ⚠ The library is called libg1smokehost and not g1smokehost, and that is not decoration. The stub
# generator names its output <library>.so, which is what a SONAME and a DT_NEEDED entry hold, and -l
# prepends "lib" — so every Sony library in nids/ is already called libkernel, libScePosix and so on.
# Drop the prefix and `-lg1smokehost` looks for libg1smokehost.so and finds nothing.
[[ -s ${OUT}/hoststub/libg1smokehost.so ]] || die "no libg1smokehost.so stub"

# --- a loadable module, packaged beside the eboot (ORB-42.3) -------------------
# Linked with orbsdk-module.pc and made a SELF with --prx; main.cpp loads it from /app0.
read -r -a MODCFLAGS <<<"--target=${TRIPLE} --sysroot=${SR} -O2 $("${PC[@]}" --cflags orbsdk-module)"
read -r -a MODLIBS <<<"--target=${TRIPLE} --sysroot=${SR} $("${PC[@]}" --libs orbsdk-module)"
"${ORBSDK_LLVM_BIN}/clang" "${MODCFLAGS[@]}" -c "${HERE}/module/g1mod.c" -o "${OUT}/g1mod.o" || die "module compile failed"
"${ORBSDK_LLVM_BIN}/clang++" "${MODCFLAGS[@]}" -std=c++17 -include orbis_prefix.h -c "${HERE}/module/g1modxx.cpp" -o "${OUT}/g1modxx.o" \
  || die "module compile failed"
# ⚠ THE grep IS NEEDED AND THE PIPELINE AROUND IT HIDES REAL FAILURES. lld warns `cannot find entry
# symbol _start; not setting start address` on every module link, because orbis.ld has ENTRY(_start)
# and crtlib.o has no _start - correct for a shared object, and noise. But piping into grep makes the
# pipeline's status grep's and `|| true` discards even that, so a link that failed for any OTHER
# reason used to be silent - and `[[ -s ]]` was the only detector left, which was no detector at all:
# OUT is never emptied, so the previous run's g1mod.elf passed the size test and this script went on
# to package and deploy A STALE MODULE UNDER A FRESH BUILD NAME. On a console where a person installs
# every package by hand, that is the worst failure this script can have.
#
# So the link writes its diagnostics to a file, the exit status is the script's own, and the stale
# output is removed before the link rather than trusted after it. ORB-65.
link_module() {  # $1: output .elf, rest: the link line
  local out="$1"; shift
  rm -f "${out}"
  if ! "$@" -o "${out}" 2> "${out}.log"; then
    grep -v 'cannot find entry symbol _start' "${out}.log" >&2 || true
    die "module link failed: $(basename "${out}")"
  fi
  grep -v 'cannot find entry symbol _start' "${out}.log" >&2 || true
}
link_module "${OUT}/g1mod.elf" "${ORBSDK_LLVM_BIN}/clang++" "${OUT}/g1mod.o" "${OUT}/g1modxx.o" "${MODLIBS[@]}"
[[ -s ${OUT}/g1mod.elf ]] || die "module link produced no g1mod.elf"
"${ORBSDK_ROOT}/runtime/crt/check-elf.sh" module "${OUT}/g1mod.elf" || die "the module breaks the crt contract (ORB-36)"
"${FSELF}" build "${OUT}/g1mod.elf" --oelf "${OUT}/g1mod.oelf" --prx "${OUT}/g1mod.prx" \
    --paid 0x3800000000000011 >/dev/null || die "orbis-elf --prx failed"
[[ -s ${OUT}/g1mod.prx ]] || die "orbis-elf produced no g1mod.prx"
printf 'ok       module g1mod.prx %s\n' "$(du -h "${OUT}/g1mod.prx" | cut -f1)"

# --- a second module, which imports from the eboot (ORB-26 AC6) ----------------
# Separate from g1mod so that a loader that refuses to bind an executable's exports costs this probe
# and not the constructor, libc++, DT_INIT and unload checks g1mod already covers.
"${ORBSDK_LLVM_BIN}/clang" "${MODCFLAGS[@]}" -c "${HERE}/module/g1probe.c" -o "${OUT}/g1probe.o" \
  || die "g1probe compile failed"
link_module "${OUT}/g1probe.elf" "${ORBSDK_LLVM_BIN}/clang++" "${OUT}/g1probe.o" \
  -L"${OUT}/hoststub" -lg1smokehost "${MODLIBS[@]}"
[[ -s ${OUT}/g1probe.elf ]] || die "g1probe link failed"
"${ORBSDK_ROOT}/runtime/crt/check-elf.sh" module "${OUT}/g1probe.elf" || die "g1probe breaks the crt contract (ORB-36)"
# Two databases: nids/ for libkernel and the eboot's own for libg1smokehost. A library nids/ already
# places cannot be renamed by the second one — orbis-elf refuses that — so AC5 still holds.
"${FSELF}" build "${OUT}/g1probe.elf" --oelf "${OUT}/g1probe.oelf" --prx "${OUT}/g1probe.prx" \
    --paid 0x3800000000000011 --nids "${ORBSDK_ROOT}/nids" --nids "${OUT}/hostdb" >/dev/null \
  || die "orbis-elf on g1probe failed"
[[ -s ${OUT}/g1probe.prx ]] || die "orbis-elf produced no g1probe.prx"
printf 'ok       module g1probe.prx %s, importing libg1smokehost from g1smoke\n' "$(du -h "${OUT}/g1probe.prx" | cut -f1)"

# --- package -----------------------------------------------------------------
MAKEPKG="${ORBSDK_ROOT}/tools/make-pkg.sh"
[[ -x ${MAKEPKG} ]] || incomplete "no make-pkg.sh at ${MAKEPKG}"

# ⚠ Take the path make-pkg REPORTS rather than globbing. The directory holds two entries — the real
# IV0000-..._00-....pkg and a <TITLE_ID>.pkg symlink to it — so `find | head -1` returns whichever
# the filesystem lists first, and `du -h` on the symlink prints 0B, which reads exactly like a
# failed build in the log.
# ⚠ ORBSDK_SCE_MODULES exists to let one run answer what sce_module/ actually needs (ORB-79.4): a
# space-separated list of files, replacing the SDK's default pair. Two packages under two title ids,
# differing in exactly this, is how "the loader wants a libc" was told apart from "the loader wants
# Fios2". Unset, the package is built the ordinary way.
SCEMOD_ARGS=()
for m in ${ORBSDK_SCE_MODULES:-}; do SCEMOD_ARGS+=(--sce-module "${m}"); done
(( ${#SCEMOD_ARGS[@]} )) && printf 'sce_mod  %s\n' "${ORBSDK_SCE_MODULES}"
pkgline="$("${MAKEPKG}" --eboot "${OUT}/eboot.bin" --out-dir "${OUT}" \
             --title-id "${TITLE_ID}" --title "orbsdk G1 smoke" --extra "${OUT}/g1mod.prx:g1mod.prx" \
             --extra "${OUT}/g1probe.prx:g1probe.prx" ${SCEMOD_ARGS+"${SCEMOD_ARGS[@]}"} \
             | tee /dev/stderr | grep '^pkg: ')" \
  || die "make-pkg failed"
PKG="$(sed -n 's/^pkg: \(.*\) (.*)$/\1/p' <<<"${pkgline}")"
[[ -n ${PKG} && -s ${PKG} ]] || die "make-pkg reported no usable package: ${pkgline:-<no output>}"
printf 'ok       pkg %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }

# The console file must say which build it is, and so must the log the run writes. ⚠ PKG_STEM is the
# string the program was compiled with — not a second copy of the expression, which would drift, and
# the point of ORB-91 is that the stamp and the filename cannot disagree. Only the minute is added
# here, for the reason stated where PKG_STEM is built; deploy.sh then appends the date, so what lands
# is <PKG_STEM>-<HHMM>-<YYYYMMDD>.pkg. See doc-4.
"${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --name "${PKG_STEM}-$(date '+%H%M')" --host "${HOST:-${ORBSDK_CONSOLE}}" \
  || die "deploy failed"

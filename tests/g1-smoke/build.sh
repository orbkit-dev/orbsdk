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
ROOT="$(cd "${HERE}/../.." && pwd)"
CACHE="${ORBIS_CACHE:-${HOME}/.orbis}"
SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"
COMPAT="${ORBIS_COMPAT_DIR:-${ROOT}/../orbis-compat}"
KIT="${ORBIS_KIT_DIR:-${ROOT}/../orbis-porting-kit}"
PREFIX="${ORBIS_BUILD:-${ROOT}/build}/prefix-narrow"
OUT="${HERE}/build"

TITLE_ID="${TITLE_ID:-ORBS00001}"
DEPLOY=0
WITHOUT=()
NO_TRANSITIONAL=0
NO_SIGNAL=0
DEFINES=()
LABEL=""
HOST="${ORBIS_CONSOLE:-192.168.50.231}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --host)   shift; HOST="${1:?--host needs an address}" ;;
    --without) shift; WITHOUT+=("${1:?--without needs an archive member, e.g. orbis_cv_fix.o}") ;;
    --define)  shift; DEFINES+=("-D${1:?--define needs NAME or NAME=VALUE}") ;;
    --no-transitional) NO_TRANSITIONAL=1 ;;
    --no-signal) NO_SIGNAL=1 ;;   # leave libc.a's Linux-valued signal members in (ORB-34 negative control)
    --label)   shift; LABEL="${1:?--label needs text}" ;;
    --tag)     shift; TAG="${1:?--tag needs text}" ;;
    -h|--help) printf 'usage: build.sh [--deploy] [--host <ip>] [--without <overlay-member.o>]...\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

VERSION="$(awk -F': *' '/^version:/{print $2; exit}' "${ROOT}/llvm.lock")"
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              HOSTARCH=macos-arm64 ;;
  Linux/x86_64)              HOSTARCH=linux-x64   ;;
  Linux/aarch64|Linux/arm64) HOSTARCH=linux-arm64 ;;
  *) incomplete "unsupported host" ;;
esac
BIN="${CACHE}/llvm/${VERSION}/${HOSTARCH}/bin"

[[ -x ${BIN}/clang++ ]]        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
[[ -s ${PREFIX}/lib/libc++.a ]] || incomplete "no narrow runtimes; run scripts/build-runtimes.sh --abi narrow"
[[ -e ${SDK}/link.x ]]         || incomplete "no SDK at ${SDK}"
[[ -d ${COMPAT}/include ]]     || incomplete "no overlay at ${COMPAT}"
[[ -d ${KIT}/cmake ]]          || incomplete "no porting kit at ${KIT}"

mkdir -p "${OUT}"
TRIPLE="x86_64-unknown-freebsd11"

# ⚠ -nostdinc++ with our include dir first. Without it the SDK's libc++ 11 headers are found and the
# program compiles against a different library than it links against — which fails at runtime, far
# from here, in whatever first touches a changed layout.
CXXFLAGS=(
  "--target=${TRIPLE}" -isysroot "${SDK}"
  -std=c++20 -O2 -fPIC -funwind-tables
  -D__PS4__ -DPS4 -D__ORBIS__ -D_BSD_SOURCE=1
  -nostdinc++ -isystem "${PREFIX}/include/c++/v1"
  -isystem "${ROOT}/sysroot/headers-narrow"
  -isystem "${ROOT}/sysroot/headers"
  -isystem "${COMPAT}/include"
  -isystem "${SDK}/include"
)

# The kit's link line, with our runtimes substituted for -lc++. --whole-archive on the overlay
# because nothing references an interposer; -lc last or __mmap is a duplicate symbol.
mapfile -t LIBC16 < <(find "${COMPAT}/build/libc16" -name 'libc16_*.o' 2>/dev/null | sort)
LDFLAGS=(
  "--target=${TRIPLE}" -isysroot "${SDK}"
  -nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64
  -Wl,--script="${ROOT}/sysroot/ldscripts/orbis.ld" -Wl,-z,max-page-size=0x4000
  -Wl,--eh-frame-hdr -Wl,--no-rosegment
  -L"${SDK}/lib"
)

# --- the overlay, optionally with members removed ------------------------------
#
# --without is the negative control for ORB-1 criteria 5-7. The overlay is linked --whole-archive,
# so its members are pulled in FIRST and a symbol they define is never looked for in libc++.a — the
# libc++ member that also defines it is simply never extracted. A run with the overlay complete
# therefore tests the overlay's implementation, not ours, and proves nothing about whether the
# overlay's version can be deleted. Dropping the member is the only way to make the question real.
OVERLAY="${COMPAT}/build/liborbis-compat.a"
VARIANT="overlay complete"
if (( ${#WITHOUT[@]} )); then
  OVERLAY="${OUT}/liborbis-compat-trimmed.a"
  rm -f "${OVERLAY}"
  stage="$(mktemp -d)"; ( cd "${stage}" && "${BIN}/llvm-ar" x "${COMPAT}/build/liborbis-compat.a" )
  for w in "${WITHOUT[@]}"; do
    [[ -e ${stage}/${w} ]] || die "the overlay has no member ${w}; see: llvm-ar t ${COMPAT}/build/liborbis-compat.a"
    rm -f "${stage}/${w}"
  done
  "${BIN}/llvm-ar" rcs "${OVERLAY}" "${stage}"/*.o
  rm -rf "${stage}"
  # Removing orbis_stat.o removes lstat, fstatat and stat's path anchoring as well as its layout
  # translation. The narrow transitional archive puts the first three back. See doc-6.
  for w in "${WITHOUT[@]}"; do
    # --no-transitional is the negative control for the stat-family checks: it removes the
    # interposer and does NOT put its lstat, fstatat and anchoring back, so those checks must fail.
    if [[ ${w} == orbis_stat.o && ${NO_TRANSITIONAL} == 0 ]]; then
      TRANS="${PREFIX}/lib/liborbsdk-transitional.a"
      [[ -s ${TRANS} ]] || incomplete "no ${TRANS}; run scripts/build-runtimes.sh --abi narrow"
      OVERLAY="${OVERLAY} ${TRANS}"
    fi
  done
  VARIANT="without ${WITHOUT[*]}"
  (( NO_TRANSITIONAL )) && VARIANT="${VARIANT}, NO transitional"
fi

# The libc.a members that compiled Linux's signal values in are replaced, both ABIs (ORB-34).
if (( NO_SIGNAL )); then
  VARIANT="${VARIANT}, NO signal replacements"
else
  SIG="${PREFIX}/lib/liborbsdk-signal.a"
  [[ -s ${SIG} ]] || incomplete "no ${SIG}; run scripts/build-runtimes.sh --abi narrow"
  OVERLAY="${OVERLAY} ${SIG}"
fi

[[ -n ${LABEL} ]] && VARIANT="${LABEL}; ${VARIANT}"

printf 'llvm     %s\n' "${VERSION}"
printf 'variant  %s\n' "${VARIANT}"
printf 'title    %s\n' "${TITLE_ID}"
printf 'runtimes %s\n' "${PREFIX}/lib"
printf 'overlay  %s\n' "${COMPAT}"

"${BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" -DG1_VARIANT="\"${VARIANT}\"" \
  -c "${HERE}/main.cpp" -o "${OUT}/main.o" || die "compile failed"
"${BIN}/clang++" "${CXXFLAGS[@]}" "${DEFINES[@]}" \
  -c "${HERE}/measure_structs.cpp" -o "${OUT}/measure_structs.o" || die "compile failed"

"${BIN}/clang++" "${LDFLAGS[@]}" "${OUT}/main.o" "${OUT}/measure_structs.o" \
  -Wl,--whole-archive ${OVERLAY} -Wl,--no-whole-archive \
  "${LIBC16[@]}" \
  "${PREFIX}/lib/libc++.a" "${PREFIX}/lib/libc++abi.a" "${PREFIX}/lib/libunwind.a" \
  -lc -lkernel "${COMPAT}/build/crt/crt1.o" \
  -o "${OUT}/g1smoke.elf" || die "link failed"

# ⚠ Prove our libc++ is the one that got linked, not the SDK's. A link that silently resolved
# std:: symbols from -lc++ would produce a working binary that tests nothing.
if "${BIN}/llvm-nm" --undefined-only "${OUT}/g1smoke.elf" 2>/dev/null | grep -q '__cxa_throw'; then
  die "the C++ ABI is still undefined in the executable; libc++abi did not link"
fi
printf 'ok       linked %s\n' "$(du -h "${OUT}/g1smoke.elf" | cut -f1)"

# --- eboot -------------------------------------------------------------------
# ⚠ The macOS binary is create-fself-macos, not create-fself. Searching only the Linux spelling
# finds nothing on a Mac and produces no eboot, which surfaces much later as make-pkg refusing.
# ⚠ Host directory FIRST, then name. Searching by name across directories finds
# ${SDK}/bin/linux/create-fself on a Mac — it exists, it is executable, and it dies with
# "Exec format error" one step later.
case "$(uname -s)" in
  Darwin) FSELFDIR="${SDK}/bin/macos" ;;
  Linux)  FSELFDIR="${SDK}/bin/linux" ;;
  *)      incomplete "no SDK host tools for $(uname -s)" ;;
esac
FSELF=""
for n in create-fself create-fself-macos; do
  [[ -x ${FSELFDIR}/${n} ]] && FSELF="${FSELFDIR}/${n}" && break
done
[[ -n ${FSELF} ]] || incomplete "create-fself not found in ${FSELFDIR}"

OO_PS4_TOOLCHAIN="${SDK}" "${FSELF}" \
  -in="${OUT}/g1smoke.elf" -out="${OUT}/g1smoke.oelf" \
  --eboot "${OUT}/eboot.bin" --paid 0x3800000000000011 >/dev/null || die "create-fself failed"
[[ -s ${OUT}/eboot.bin ]] || die "create-fself produced no eboot.bin"
printf 'ok       eboot %s\n' "$(du -h "${OUT}/eboot.bin" | cut -f1)"

# --- package -----------------------------------------------------------------
MAKEPKG="${KIT}/scripts/ps4/make-pkg.sh"
[[ -x ${MAKEPKG} ]] || incomplete "no make-pkg.sh at ${MAKEPKG}"

# ⚠ Take the path make-pkg REPORTS rather than globbing. The directory holds two entries — the real
# IV0000-..._00-....pkg and a <TITLE_ID>.pkg symlink to it — so `find | head -1` returns whichever
# the filesystem lists first, and `du -h` on the symlink prints 0B, which reads exactly like a
# failed build in the log.
pkgline="$("${MAKEPKG}" --eboot "${OUT}/eboot.bin" --out-dir "${OUT}" \
             --title-id "${TITLE_ID}" --title "orbsdk G1 smoke" | tee /dev/stderr | grep '^pkg: ')" \
  || die "make-pkg failed"
PKG="$(sed -n 's/^pkg: \(.*\) (.*)$/\1/p' <<<"${pkgline}")"
[[ -n ${PKG} && -s ${PKG} ]] || die "make-pkg reported no usable package: ${pkgline:-<no output>}"
printf 'ok       pkg %s (%s)\n' "$(basename "${PKG}")" "$(du -h "${PKG}" | cut -f1)"

(( DEPLOY )) || { printf 'not deploying; pass --deploy\n'; exit 0; }

# The console file must say which build it is: <what>-<tag>-<HHMM>-<date>.pkg. See doc-4.
TAG_SLUG="$(printf '%s' "${TAG:-${LABEL:-build}}" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')-$(date '+%H%M')"
"${KIT}/scripts/ps4/deploy.sh" --pkg "${PKG}" --name "g1smoke-${TITLE_ID}-${TAG_SLUG}" --host "${HOST}" \
  || die "deploy failed"

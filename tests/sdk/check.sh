#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The SDK artifact (ORB-16): packaging is reproducible, it installs, and a program built from the
# installed root with an empty environment is byte-identical to the same program built from this
# checkout.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   tests/sdk/check.sh [--rebuild] [--products]
#
# --rebuild   also builds the runtimes and the sysroot twice
# --products  also builds the smoke test, examples hello and triangle and OpenGothic twice - from the
#             installed root with only ORBIS_SDK set, then from this checkout in the same directories -
#             and requires the same ELF and eboot.bin (ORB-37)
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
REBUILD=0; PRODUCTS=0
for a in "$@"; do
  case "$a" in --rebuild) REBUILD=1 ;; --products) PRODUCTS=1 ;; *) sed -n '11,16p' "$0" >&2; exit 2 ;; esac
done
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }

VERSION="$(tr -d '[:space:]' < "${ORBSDK_ROOT}/VERSION")"
TARBALL="${ORBSDK_BUILD}/dist/orbsdk-${VERSION}-${ORBSDK_HOSTARCH}.tar.zst"
WORK="${ORBSDK_WORK}/orbsdk-sdk-check"; rm -rf "${WORK}"; mkdir -p "${WORK}"
treehash() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' f; do printf '%s ' "${f}"; orbsdk_sha256 "${f}"; done | orbsdk_sha256 | cut -c1-16); }

# 1. The same inputs give the same sysroot and the same archive.
build_all() { "${ORBSDK_ROOT}/scripts/build-sdk.sh" >/dev/null; }
if (( REBUILD )); then
  build_all || die "first build failed"
  first="$(treehash "${ORBSDK_SYSROOT}")"
  build_all || die "second build failed"
  [[ $(treehash "${ORBSDK_SYSROOT}") == "${first}" ]] || die "two builds of the same inputs gave different sysroots"
  printf 'ok       two builds give the same sysroot (%s)\n' "${first}"
fi
"${ORBSDK_ROOT}/scripts/package-sdk.sh" >/dev/null || die "package-sdk.sh failed"
a="$(orbsdk_sha256 "${TARBALL}" | cut -c1-16)"
"${ORBSDK_ROOT}/scripts/package-sdk.sh" >/dev/null || die "package-sdk.sh failed"
[[ $(orbsdk_sha256 "${TARBALL}" | cut -c1-16) == "${a}" ]] || die "two packagings gave different archives"
printf 'ok       %s is reproducible (%s)\n' "$(basename "${TARBALL}")" "${a}"

# 2. It installs.
tar -xf "${TARBALL}" -C "${WORK}" || die "the archive does not unpack"
ROOT="${WORK}/orbsdk-${VERSION}-${ORBSDK_HOSTARCH}"
"${ROOT}/install.sh" >/dev/null || die "install.sh failed"
! grep -rqs -- "${ORBSDK_ROOT}" "${ROOT}/bin" "${ROOT}/share" || die "the installed SDK names this checkout"
printf 'ok       installs to %s\n' "${ROOT}"

#    get.sh installs it from a release, puts it on PATH, and refuses a file that SHA256SUMS does not name so.
REL="${WORK}/releases/v${VERSION}"; mkdir -p "${REL}" "${WORK}/home"; cp "${TARBALL}" "${REL}/"
(cd "${REL}" && printf '%s  %s\n' "$(orbsdk_sha256 "$(basename "${TARBALL}")")" "$(basename "${TARBALL}")" > SHA256SUMS)
get() { env HOME="${WORK}/home" SHELL=/bin/bash ORBIS_CACHE="${ORBSDK_CACHE}" ORBSDK_RELEASES="file://${WORK}/releases" bash -s -- --version "${VERSION}" < "${ORBSDK_ROOT}/get.sh"; }
get >/dev/null || die "get.sh failed"
# shellcheck disable=SC2016
env HOME="${WORK}/home" bash -c '. "${HOME}/.bashrc"; orbis-clang --version && prospero-clang --version && orbis-new --check' >/dev/null || die "get.sh did not put the SDK on PATH"
rm -rf "${WORK}/home/.orbsdk"; printf x >> "${REL}/$(basename "${TARBALL}")"
! get >/dev/null 2>&1 || die "get.sh installed an archive with a wrong checksum"
[[ -z $(ls -A "${WORK}/home/.orbsdk") ]] || die "get.sh left something behind after a failure"
rm -rf "${WORK:?}/releases" "${WORK:?}/home"
printf 'ok       get.sh installs a release and refuses a wrong checksum\n'

#    LICENSES.md names every library, and the texts that it names are there.
for c in "" prospero/; do
  for f in "${ROOT}/${c}"sysroot/usr/lib/*.[ao] "${ROOT}/${c}"portlibs/lib/*.a; do
    n="$(basename "${f}" | sed 's/^libgallium-.*/libgallium-*.a/')"
    grep -qF "\`${n}\`" "${ROOT}/LICENSES.md" || die "LICENSES.md does not name ${c}${n}"
  done
  while read -r d; do
    [[ -n $(ls "${ROOT}/${c}${d}" 2>/dev/null) ]] || die "LICENSES.md names ${c}${d}, and no text is there"
    [[ ${d} == */orbsdk || ${d} == */zlib || -s ${ROOT}/${c}${d}/NOTICES ]] || die "${c}${d} has no NOTICES"
  done < <(grep -oE '(sysroot/usr|portlibs)/share/licenses/[A-Za-z0-9_-]+' "${ROOT}/LICENSES.md" | sort -u)
done
for f in LICENSE.txt GPL-3.0.txt LICENSE-dotnet.txt NOTICES-dotnet.txt NOTICE; do
  [[ -s ${ROOT}/libexec/liborbispkg/${f} ]] || die "PkgTool.Core has no ${f}"
done
printf 'ok       the licence texts of every library are in the archive\n'

#    No file names a directory of the computer that built it.
named="$(find "${ROOT}" -path "${ROOT}/llvm" -prune -o -type f -print0 |
  LC_ALL=C xargs -0 grep -laF -e "${HOME}/" -e "${ORBSDK_ROOT}" -e "${ORBSDK_CACHE}" -e "${ORBSDK_WORK}" -e "${HOME//\//_}_" || true)"
[[ -z ${named} ]] || die "files with a path of this computer: $(head -5 <<<"${named}" | tr '\n' ' ')"
printf 'ok       no file has a path of this computer\n'

#    PkgTool.Core needs only what every system has.
if [[ $(uname -s) == Darwin ]]; then needs="$(otool -L "${ROOT}/libexec/liborbispkg/PkgTool.Core" | sed 1d | grep -vE '^[[:space:]]*(/usr/lib/|/System/)' || true)"
else needs="$(ldd "${ROOT}/libexec/liborbispkg/PkgTool.Core" | grep -E 'not found|=> /(nix|home|usr/local)/' || true)"; fi
[[ -z ${needs} ]] || die "PkgTool.Core needs ${needs}"
printf 'ok       PkgTool.Core needs only libraries of the system\n'

# 3. For both consoles, examples/hello from the installed root, with nothing set and the system's own shell tools
#    first, then from this checkout in the same directory, because the ELF has the paths that it was compiled from.
cp -R "${ORBSDK_ROOT}/examples/hello" "${WORK}/src"
STICKY=(-DCMAKE_BUILD_TYPE=Release "-DPS4_APP_BUILD_DATE_STICKY=2000-01-01 00:00")
CLEAN="/usr/bin:/bin"
for p in cmake ninja glslang glslangValidator lftp; do
  ! command -v "${p}" >/dev/null || CLEAN+=":$(dirname "$(command -v "${p}")")"
done
hello() ( # hello <target> <its bin/ in an installed SDK>
  B="${WORK}/b-$1"; F="${WORK}/from-installed-$1"
  env -i HOME="${HOME}" PATH="${CLEAN}" bash -c '"$0" -G Ninja -S "$1" -B "$2" "${@:3}" && cmake --build "$2"' \
    "${ROOT}/$2/$1-cmake" "${WORK}/src" "${B}" "${STICKY[@]}" > "${WORK}/installed-$1.log" 2>&1 \
    || { tail -5 "${WORK}/installed-$1.log" >&2; die "hello does not build for $1 from the installed SDK"; }
  mkdir -p "${F}"; cp "${B}/hello" "${B}/eboot.bin" "${F}/"
  # Not compared: PkgTool.Core writes a different .pkg on every run from the same eboot.bin.
  if [[ $1 == orbis ]]; then [[ -s ${B}/ORBS00008.pkg ]]; else [[ -s ${B}/ORBS00008/sce_sys/param.json ]]; fi \
    || die "the installed SDK made nothing to install for $1"
  rm -rf "${B}"
  cmake -G Ninja -S "${WORK}/src" -B "${B}" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DORBSDK_TARGET="$1" "${STICKY[@]}" \
    > "${WORK}/checkout-$1.log" 2>&1 && cmake --build "${B}" >> "${WORK}/checkout-$1.log" 2>&1 || die "hello does not build for $1 from the checkout"
  for f in hello eboot.bin; do
    cmp -s "${F}/${f}" "${B}/${f}" || die "${f} for $1 differs between the installed SDK and the checkout"
  done
  printf 'ok       hello for %s: ELF and eboot.bin from the installed SDK equal the checkout build, and it packages\n' "$1"
)
hello orbis bin & a=$!; hello prospero prospero/bin & b=$!
wait "${a}" || exit 1; wait "${b}" || exit 1

#    A project of each type that orbis-new makes, for both consoles, with nothing set.
project() ( # project <type>
  env -i HOME="${HOME}" PATH="${CLEAN}" bash -c \
    '"$0/bin/orbis-new" "new-$1" --type "$1" --dir "$2" && "$2/new-$1/build.sh" ps4 && "$2/new-$1/build.sh" ps5' \
    "${ROOT}" "$1" "${WORK}" > "${WORK}/new-$1.log" 2>&1 || { tail -5 "${WORK}/new-$1.log" >&2; die "a new $1 project does not build"; }
  compgen -G "${WORK}/new-$1/build/ps4/TMPS*.pkg" >/dev/null && compgen -G "${WORK}/new-$1/build/ps5/TMPS*/eboot.bin" >/dev/null \
    || die "a new $1 project makes nothing to install"
)
pids=(); for t in c cpp vulkan sdl2; do project "${t}" & pids+=($!); done
for p in "${pids[@]}"; do wait "${p}" || exit 1; done
printf 'ok       orbis-new: c, cpp, vulkan and sdl2 projects build for both consoles from the installed SDK\n'

#    A clone of a project has no .orbsdk, and no build/. The SDK on PATH is enough.
mkdir "${WORK}/clone"; (cd "${WORK}/new-c" && cp build.sh CMakeLists.txt main.c "${WORK}/clone/")
for c in ps4 ps5; do
  env -i HOME="${HOME}" PATH="${ROOT}/bin:${CLEAN}" "${WORK}/clone/build.sh" "${c}" > "${WORK}/clone.log" 2>&1 || { tail -5 "${WORK}/clone.log" >&2; die "a cloned project does not build for ${c}"; }
done
! env -i HOME="${HOME}" PATH="${CLEAN}" "${WORK}/clone/build.sh" ps4 2>/dev/null || die "a project built without an SDK"
printf 'ok       a cloned project builds with the SDK on PATH\n'

# 4. The products, with only ORBIS_SDK set (step 3 already ran the SDK's own scripts under the system's
#    bash 3.2; these test scripts are the checkout's and want bash 4), then from this checkout
#    in the same directories, because the ELF carries its own source paths; ps4-app's build stamp
#    is pinned by ORBSDK_BUILD_DATE.
(( PRODUCTS )) || exit 0
PW="${WORK}/products"
CT="${PW}/orbsdk-console-test/orbis"
OUTS=("${CT}/test.elf" "${CT}/eboot.bin" "${CT}/testmod.prx" "${CT}/importer.prx"
      "${PW}/orbsdk-examples/hello/hello" "${PW}/orbsdk-examples/hello/eboot.bin"
      "${PW}/orbsdk-examples/triangle/triangle" "${PW}/orbsdk-examples/triangle/eboot.bin"
      "${PW}/opengothic-orbis/opengothic/Gothic2Notr.elf" "${PW}/opengothic-orbis/opengothic/eboot.bin")
build_products() {  # $1: label; the rest: the environment
  local label="$1"; shift
  rm -rf "${PW:?}"
  for t in tests/console tests/examples ports/opengothic; do
    env -i HOME="${HOME}" ORBSDK_WORK="${PW}" "ORBSDK_BUILD_DATE=2000-01-01 00:00" "$@" \
      "${BASH}" "${ORBSDK_ROOT}/${t}/build.sh" > "${WORK}/${label}-${t##*/}.log" 2>&1 \
      || { tail -5 "${WORK}/${label}-${t##*/}.log" >&2; die "${t} does not build ${label}"; }
  done
  mkdir -p "${WORK}/${label}"
  local i=0
  for f in "${OUTS[@]}"; do cp "${f}" "${WORK}/${label}/${i}"; i=$((i+1)); done
}
build_products installed PATH="${PATH}" ORBIS_SDK="${ROOT}"
build_products checkout PATH="${PATH}"
i=0
for f in "${OUTS[@]}"; do
  cmp -s "${WORK}/installed/${i}" "${WORK}/checkout/${i}" || die "$(basename "${f}") differs between the installed SDK and the checkout"
  i=$((i+1))
done
printf 'ok       console test, hello, triangle, OpenGothic: ELF and eboot.bin from ORBIS_SDK alone equal the checkout build\n'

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
treehash() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-16); }

# 1. The same inputs give the same sysroot and the same archive.
# The whole cycle, in the order doc-10 states: the sysroot's headers, the C library on them, the C++
# runtime on both, then the sysroot again.
build_all() {
  for step in build-sysroot.sh build-libc.sh build-runtimes.sh build-sysroot.sh; do
    "${ORBSDK_ROOT}/scripts/${step}" >/dev/null || return 1
  done
}
if (( REBUILD )); then
  build_all || die "first build failed"
  first="$(treehash "${ORBSDK_SYSROOT}")"
  build_all || die "second build failed"
  [[ $(treehash "${ORBSDK_SYSROOT}") == "${first}" ]] || die "two builds of the same inputs gave different sysroots"
  printf 'ok       two builds give the same sysroot (%s)\n' "${first}"
fi
"${ORBSDK_ROOT}/scripts/package-sdk.sh" >/dev/null || die "package-sdk.sh failed"
a="$(shasum -a 256 "${TARBALL}" | cut -c1-16)"
"${ORBSDK_ROOT}/scripts/package-sdk.sh" >/dev/null || die "package-sdk.sh failed"
[[ $(shasum -a 256 "${TARBALL}" | cut -c1-16) == "${a}" ]] || die "two packagings gave different archives"
printf 'ok       %s is reproducible (%s)\n' "$(basename "${TARBALL}")" "${a}"

# 2. It installs.
tar -xf "${TARBALL}" -C "${WORK}" || die "the archive does not unpack"
ROOT="${WORK}/orbsdk-${VERSION}-${ORBSDK_HOSTARCH}"
"${ROOT}/install.sh" >/dev/null || die "install.sh failed"
! grep -rqs -- "${ORBSDK_ROOT}" "${ROOT}/bin" "${ROOT}/share" || die "the installed SDK names this checkout"
printf 'ok       installs to %s\n' "${ROOT}"

# 3. examples/hello from the installed root, with nothing set and the system's own shell tools first,
#    then from this checkout in the same directory. The post-link tool no longer needs that — orbis-elf
#    records the input's basename, not the path it was handed (ORB-26) — but the ELF does: __FILE__ and
#    the debug paths inside it come from where it was compiled.
cp -R "${ORBSDK_ROOT}/examples/hello" "${WORK}/src"
STICKY=(-DCMAKE_BUILD_TYPE=Release "-DPS4_APP_BUILD_DATE_STICKY=2000-01-01 00:00")
B="${WORK}/b"
env -i HOME="${HOME}" PATH="/usr/bin:/bin:$(dirname "$(command -v cmake)"):$(dirname "$(command -v ninja)")" \
  bash -c '"$0"/bin/orbis-cmake -G Ninja -S "$1" -B "$2" "${@:3}" && cmake --build "$2"' \
  "${ROOT}" "${WORK}/src" "${B}" "${STICKY[@]}" > "${WORK}/installed.log" 2>&1 || { tail -5 "${WORK}/installed.log" >&2; die "hello does not build from the installed SDK"; }
mkdir -p "${WORK}/from-installed"; cp "${B}/hello" "${B}/eboot.bin" "${B}"/IV0000-*.pkg "${WORK}/from-installed/"
rm -rf "${B}"
cmake -G Ninja -S "${WORK}/src" -B "${B}" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" "${STICKY[@]}" > "${WORK}/checkout.log" 2>&1 \
  && cmake --build "${B}" >> "${WORK}/checkout.log" 2>&1 || die "hello does not build from the checkout"
# Not the .pkg: PkgTool.Core writes a different one on every run from the same eboot.bin.
for f in hello eboot.bin; do
  cmp -s "${WORK}/from-installed/${f}" "${B}/${f}" || die "${f} differs between the installed SDK and the checkout"
done
ls "${WORK}"/from-installed/IV0000-ORBS00008_00-*.pkg >/dev/null 2>&1 || die "the installed SDK made no .pkg"
printf 'ok       hello: ELF and eboot.bin from the installed SDK equal the checkout build, and it packages\n'

# 4. The products, with only ORBIS_SDK set (step 3 already ran the SDK's own scripts under the system's
#    bash 3.2; these test scripts are the checkout's and want bash 4), then from this checkout
#    in the same directories, because the ELF carries its own source paths; ps4-app's build stamp
#    is pinned by ORBSDK_BUILD_DATE.
(( PRODUCTS )) || exit 0
PW="${WORK}/products"
OUTS=(tests/g1-smoke/build/g1smoke.elf tests/g1-smoke/build/eboot.bin tests/g1-smoke/build/g1mod.prx
      tests/g1-smoke/build/g1probe.prx
      "${PW}/orbsdk-examples/hello/hello" "${PW}/orbsdk-examples/hello/eboot.bin"
      "${PW}/orbsdk-examples/triangle/triangle" "${PW}/orbsdk-examples/triangle/eboot.bin"
      "${PW}/opengothic-ps4-orbsdk/opengothic/Gothic2Notr.elf" "${PW}/opengothic-ps4-orbsdk/opengothic/eboot.bin")
build_products() {  # $1: label; the rest: the environment
  local label="$1"; shift
  rm -rf "${PW}" "${ORBSDK_ROOT}/tests/g1-smoke/build"
  for t in g1-smoke examples opengothic; do
    env -i HOME="${HOME}" ORBSDK_WORK="${PW}" "ORBSDK_BUILD_DATE=2000-01-01 00:00" "$@" \
      "${BASH}" "${ORBSDK_ROOT}/tests/${t}/build.sh" > "${WORK}/${label}-${t}.log" 2>&1 \
      || { tail -5 "${WORK}/${label}-${t}.log" >&2; die "${t} does not build ${label}"; }
  done
  mkdir -p "${WORK}/${label}"
  local i=0
  for f in "${OUTS[@]}"; do cp "$(cd "${ORBSDK_ROOT}" && realpath "${f}")" "${WORK}/${label}/${i}"; i=$((i+1)); done
}
build_products installed PATH="${PATH}" ORBIS_SDK="${ROOT}"
build_products checkout PATH="${PATH}"
i=0
for f in "${OUTS[@]}"; do
  cmp -s "${WORK}/installed/${i}" "${WORK}/checkout/${i}" || die "$(basename "${f}") differs between the installed SDK and the checkout"
  i=$((i+1))
done
printf 'ok       smoke, hello, triangle, OpenGothic: ELF and eboot.bin from ORBIS_SDK alone equal the checkout build\n'

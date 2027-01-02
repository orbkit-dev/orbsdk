#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build Sonic 3 A.I.R. for the console that ORBSDK_TARGET names. The sources are upstream's at the commit of a release,
# with the patches beside this script, and the game's data is from that release. The ROM is never in it: a person copies
# it to the console. SONIC3AIR_DIR names another checkout, which is built as it is.
#
#   ports/sonic3air/build.sh [--deploy] [--tag <text>] [--host <ip>] [--jobs N]
#
# --deploy copies the package, or the PlayStation 5's folder, to the console. TITLE_ID and TITLE name another title,
# APP_VERSION the version of the package (01.00).
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
# shellcheck source=../../scripts/stale-build.sh
source "${ORBSDK_ROOT}/scripts/stale-build.sh"

RELEASE="https://github.com/Eukaryot/sonic3air/releases/download/v26.08.15.0-test/sonic3air_game.zip"
RELEASE_SHA256=33e3ea128d557acb9aa299e1942b37c720145d4786c8e1a9699ab394949cc2d2
# Mozilla's list of the authorities that sign the certificates of servers, as curl's project publishes it.
CERTIFICATES="https://curl.se/ca/cacert-2026-12-03.pem"
CERTIFICATES_SHA256=e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12

JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
DEPLOY=0; TAG=build; HOST="${ORBSDK_CONSOLE:-}"
TITLE_ID="${TITLE_ID:-ORBS10003}"; TITLE="${TITLE:-Sonic 3 A.I.R.}"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
usage() { sed -n '9p' "$0" >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=1 ;;
    --tag)    shift; TAG="${1:?--tag needs text}" ;;
    --host)   shift; HOST="${1:?--host needs an address}" ;;
    --jobs)   shift; JOBS="${1:?--jobs needs a number}" ;;
    *) usage ;;
  esac
  shift
done

PORT="${ORBSDK_ROOT}/ports/sonic3air"; WORK="${ORBSDK_WORK}/sonic3air-${ORBSDK_TARGET}"
SRC="${SONIC3AIR_DIR:-}"
[[ -n ${SRC} ]] || SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" sonic3air)" || exit $?
[[ -d ${SRC}/librmx/source ]] || incomplete "no Sonic 3 A.I.R. in ${SRC}"
for lib in libgl sdl2 zlib; do
  "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check "${lib}" >/dev/null \
    || incomplete "no current ${lib}; run tools/orbis-portlib.sh build ${lib}"
done
orbsdk_fresh_build_dir "${WORK}" || exit 4
printf 'target   %s\nsource   %s\nwork     %s\nportlibs %s\n' "${ORBSDK_TARGET}" "${SRC}" "${WORK}" "${ORBSDK_PORTLIBS}"

# download <address> <sha256> <file>
download() {
  [[ ! -f $3 || $(orbsdk_sha256 "$3") != "$2" ]] || return 0
  curl --fail --silent --show-error --location --retry 3 --output "$3.$$" "$1" || die "cannot download $1"
  [[ $(orbsdk_sha256 "$3.$$") == "$2" ]] || die "$1 is not the file that this script names"
  mv "$3.$$" "$3"
}
DOWNLOADS="${ORBSDK_CACHE}/downloads"; mkdir -p "${DOWNLOADS}" "${WORK}"
ZIP="${DOWNLOADS}/sonic3air-${RELEASE_SHA256:0:12}.zip"; download "${RELEASE}" "${RELEASE_SHA256}" "${ZIP}"
PEM="${DOWNLOADS}/cacert-${CERTIFICATES_SHA256:0:12}.pem"; download "${CERTIFICATES}" "${CERTIFICATES_SHA256}" "${PEM}"
LIBRARIES="$("${PORT}/libraries.sh" --jobs "${JOBS}")" || exit $?
unzip -qo "${ZIP}" 'sonic3air_game/data/*' -d "${WORK}/release" || die "the release cannot be unpacked"

LICENSES="${WORK}/licenses"; PARTS="${SRC}/Oxygen/sonic3air/_master_image_template/doc/license-thirdparty"
"${ORBSDK_ROOT}/scripts/port-licenses.sh" "${LICENSES}" "${SRC}/LICENSE" SDL2 orbis-mesa zlib || exit $?
cp "${PARTS}/glew_LICENSE.txt" "${PARTS}/jsoncpp_LICENSE.txt" "${SRC}/Oxygen/oxygenengine/data/font/ttf/DroidSans_LICENSE.txt" "${LICENSES}/"
for l in libogg libvorbis; do cp "${SRC}/framework/external/ogg-vorbis/${l}/COPYING" "${LICENSES}/${l}_COPYING.txt"; done
cp "${LIBRARIES}"/licenses/* "${LICENSES}/"
# The sound chips and the image filters have their terms at the head of each file, and no other text.
mkdir -p "${LICENSES}/sound" "${LICENSES}/shader"
cp "${SRC}"/Oxygen/oxygenengine/source/oxygen/simulation/sound/{blip_buf,sn76489,ym2612}.cpp "${LICENSES}/sound/"
cp "${SRC}"/Oxygen/oxygenengine/data/shader/upscaler_{hqx,xbrz-freescale-pass0,xbrz-freescale-pass1}.shader "${LICENSES}/shader/"

cmake -G Ninja -S "${PORT}" -B "${WORK}/build" \
  -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release -DORBIS_BUILD_PKG=ON \
  -DSOURCE="${SRC}" -DDATA="${WORK}/release/sonic3air_game" -DORBSDK_EXTRA_PREFIXES="${LIBRARIES}" -DCERTIFICATES="${PEM}" \
  -DTITLE_ID="${TITLE_ID}" "-DTITLE=${TITLE}" \
  -DAPP_VERSION="${APP_VERSION:-01.00}" -DLICENSES="${LICENSES}" \
  > "${WORK}/configure.log" 2>&1 || { tail -5 "${WORK}/configure.log" >&2; die "configure failed; see ${WORK}/configure.log"; }
cmake --build "${WORK}/build" -j "${JOBS}" > "${WORK}/make.log" 2>&1 \
  || { grep -E 'error:|undefined symbol' "${WORK}/make.log" >&2; die "build failed; see ${WORK}/make.log"; }

OUT="${WORK}/build"
if [[ ${ORBSDK_TARGET} == prospero ]]; then
  printf 'ok       %s\n' "${OUT}/${TITLE_ID}"
  (( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --app "${OUT}/${TITLE_ID}" --host "${HOST}" || die "deploy failed"
  exit 0
fi
PKG="${OUT}/IV0000-${TITLE_ID}_00-SONIC3AIR0000000.pkg"
[[ -s ${PKG} ]] || die "no package for ${TITLE_ID} in ${OUT}"
printf 'ok       %s\n' "${PKG}"
(( ! DEPLOY )) || "${ORBSDK_ROOT}/tools/deploy.sh" --pkg "${PKG}" --host "${HOST}" \
  --name "sonic3air-${TITLE_ID}-$(printf '%s' "${TAG}" | tr -cs 'A-Za-z0-9' '-')" || die "deploy failed"

#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build curl and mbedTLS, with which the game downloads its soundtrack, into a prefix of their own, for the console that
# ORBSDK_TARGET names, and print the prefix. They are built once for each sysroot and version of these files. doc-45.
#
#   ports/sonic3air/libraries.sh [--jobs N]
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"
JOBS="$( (command -v sysctl >/dev/null && sysctl -n hw.ncpu) || nproc || echo 4)"
[[ $# -eq 0 ]] || { [[ $# -eq 2 && $1 == --jobs ]] || { sed -n '8p' "$0" >&2; exit 2; }; JOBS="$2"; }

MBEDTLS=(mbedtls-4.1.2 https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-4.1.2/mbedtls-4.1.2.tar.bz2
  392215e5e4846df04e2f4c4516079303bd73edde837d8f3e68fb4d4d7ddf0126)
CURL=(curl-8.24.0 https://github.com/curl/curl/releases/download/curl-8_24_0/curl-8.24.0.tar.xz
  fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174)

[[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || { printf 'INCOMPLETE  no sysroot; run scripts/build-sdk.sh\n' >&2; exit 4; }
PORT="${ORBSDK_ROOT}/ports/sonic3air"
KEY="$( { cat "$0" "${PORT}/entropy.c" "${ORBSDK_SYSROOT}/.orbsdk-abi"; printf '%s\n' "${ORBSDK_SYSROOT}"; } \
  | git hash-object --stdin | cut -c1-12)"
WORK="${ORBSDK_WORK}/sonic3air-libraries-${ORBSDK_TARGET}"; PREFIX="${WORK}/prefix"
if [[ $(cat "${WORK}/.done" 2>/dev/null || true) == "${KEY}" ]]; then printf '%s\n' "${PREFIX}"; exit 0; fi
rm -rf "${WORK:?}"; mkdir -p "${PREFIX}"
CC="${ORBSDK_BIN}/${ORBSDK_TARGET}-clang"

# with_cmake <build directory> <sources> <options>...
with_cmake() {
  local build="$1" src="$2"; shift 2
  cmake -G Ninja -S "${src}" -B "${build}" -DCMAKE_TOOLCHAIN_FILE="${ORBSDK_TOOLCHAIN}" -DCMAKE_BUILD_TYPE=Release \
    -DORBSDK_EXTRA_PREFIXES="${PREFIX}" -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DCMAKE_C_FLAGS="-ffile-prefix-map=${src}=." "$@" \
    && cmake --build "${build}" -j "${JOBS}" && cmake --install "${build}"
}
build_mbedtls() {
  local src
  src="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" "${MBEDTLS[@]}")" || return 1
  printf '#undef MBEDTLS_PSA_BUILTIN_GET_ENTROPY\n#define MBEDTLS_PSA_DRIVER_GET_ENTROPY\n' > "${WORK}/crypto_config.h"
  with_cmake "${WORK}/mbedtls" "${src}" -DTF_PSA_CRYPTO_USER_CONFIG_FILE="${WORK}/crypto_config.h" -DENABLE_PROGRAMS=OFF \
    -DENABLE_TESTING=OFF -DMBEDTLS_FATAL_WARNINGS=OFF -DTF_PSA_CRYPTO_FATAL_WARNINGS=OFF || return 1
  # mbedcrypto is a copy of tfpsacrypto under its older name, which curl looks for.
  "${CC}" -O2 -I"${PREFIX}/include" -c "${PORT}/entropy.c" -o "${WORK}/entropy.o" \
    && "${ORBSDK_LLVM_BIN}/llvm-ar" rs "${PREFIX}/lib/libtfpsacrypto.a" "${WORK}/entropy.o" \
    && "${ORBSDK_LLVM_BIN}/llvm-ar" rs "${PREFIX}/lib/libmbedcrypto.a" "${WORK}/entropy.o" \
    && mkdir -p "${PREFIX}/licenses" && cp "${src}/LICENSE" "${PREFIX}/licenses/mbedtls_LICENSE.txt"
}
# HTTP and HTTPS only. The certificates are a file of the package.
build_curl() {
  local src p off=()
  src="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" "${CURL[@]}")" || return 1
  for p in DICT FILE FTP GOPHER IMAP IPFS LDAP MQTT POP3 RTSP SMTP TELNET TFTP WEBSOCKETS; do off+=("-DCURL_DISABLE_${p}=ON"); done
  with_cmake "${WORK}/curl" "${src}" -DBUILD_CURL_EXE=OFF -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_TESTING=OFF \
    -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF "${off[@]}" -DCURL_USE_MBEDTLS=ON \
    -DCURL_USE_OPENSSL=OFF -DCURL_USE_LIBPSL=OFF -DCURL_USE_LIBSSH2=OFF -DUSE_NGHTTP2=OFF -DUSE_LIBIDN2=OFF -DCURL_ZLIB=OFF \
    -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DENABLE_UNIX_SOCKETS=OFF -DCURL_CA_BUNDLE=/app0/cacert.pem -DCURL_CA_PATH=none \
    && cp "${src}/COPYING" "${PREFIX}/licenses/curl_COPYING.txt"
}
for l in mbedtls curl; do
  "build_${l}" > "${WORK}/${l}.log" 2>&1 \
    || { grep -E 'error:|Error' "${WORK}/${l}.log" | head -5 >&2; printf 'FAILED  %s; see %s\n' "${l}" "${WORK}/${l}.log" >&2; exit 1; }
done
printf '%s\n' "${KEY}" > "${WORK}/.done"
printf '%s\n' "${PREFIX}"

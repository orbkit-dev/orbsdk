# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# orbsdk's paths, resolved once. Sourced by every script under tests/, scripts/ and abi/; not run.
# Each path has one override variable and a default relative to this checkout. ORB-2.
#
#   ORBSDK_ROOT        this checkout
#   ORBSDK_PORTS       the directory holding it and its sibling checkouts
#   ORBSDK_SDK         OpenOrbis SDK                    override: OO_PS4_TOOLCHAIN
#   ORBSDK_MESA_SRC    mesa-ps4 checkout                override: ORBIS_MESA_SRC
#   ORBSDK_SDL2_SRC    SDL2 checkout (orbis-2.32)       override: ORBIS_SDL2_DIR
#   ORBSDK_OPENGOTHIC  OpenGothic checkout              override: OPENGOTHIC_DIR
#   ORBSDK_SONIC3AIR   sonic3air checkout               override: SONIC3AIR_DIR
#   ORBSDK_RETROARCH   RetroArch checkout               override: RETROARCH_DIR
#   ORBSDK_VKGLCTS     VK-GL-CTS checkout               override: VKGLCTS_DIR
#   ORBSDK_BUILD       runtimes and prefixes            override: ORBIS_BUILD
#   ORBSDK_WORK        per-product build directories    override: ORBSDK_WORK
#   ORBSDK_LLVM_BIN    the pinned LLVM (llvm.lock)      override: ORBIS_CACHE (holds llvm/)
#   ORBSDK_CONSOLE     the console's address            override: ORBIS_CONSOLE
#
#   ORBSDK_PREFIX      orbsdk's C++ runtime and replacements (scripts/build-runtimes.sh)
#   ORBSDK_SYSROOT     the assembled sysroot (scripts/build-sysroot.sh)
#   ORBSDK_BIN         orbis-clang, orbis-pkg-config, orbis-cmake, orbis.ini (scripts/build-sysroot.sh)
#   ORBSDK_MESA_BUILD  Mesa's meson build directory (ports/orbis-mesa.sh)
#   ORBSDK_PORTLIBS    the portlibs prefix (decision-17)  override: ORBSDK_PORTLIBS

ORBSDK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ORBSDK_PORTS="$(cd "${ORBSDK_ROOT}/.." && pwd)"

# An installed SDK (scripts/package-sdk.sh, ORB-16): this file is <root>/share/orbsdk/scripts/env.sh,
# and the root holds the build products, the OpenOrbis tools and the LLVM.
ORBSDK_INSTALLED=0
if [[ -f ${ORBSDK_ROOT}/.orbsdk-installed ]]; then
  ORBSDK_INSTALLED=1
  _orbsdk_prefix="$(cd "${ORBSDK_ROOT}/../.." && pwd)"
  : "${ORBIS_BUILD:=${_orbsdk_prefix}}"
  : "${OO_PS4_TOOLCHAIN:=${_orbsdk_prefix}/libexec/openorbis}"
fi

ORBSDK_SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"
ORBSDK_MESA_SRC="${ORBIS_MESA_SRC:-${ORBSDK_PORTS}/mesa-ps4}"
ORBSDK_SDL2_SRC="${ORBIS_SDL2_DIR:-${ORBSDK_PORTS}/SDL2}"
ORBSDK_OPENGOTHIC="${OPENGOTHIC_DIR:-${ORBSDK_PORTS}/OpenGothic}"
ORBSDK_SONIC3AIR="${SONIC3AIR_DIR:-${ORBSDK_PORTS}/sonic3air}"
ORBSDK_RETROARCH="${RETROARCH_DIR:-${ORBSDK_PORTS}/RetroArch}"
ORBSDK_VKGLCTS="${VKGLCTS_DIR:-${ORBSDK_PORTS}/VK-GL-CTS}"
ORBSDK_BUILD="${ORBIS_BUILD:-${ORBSDK_ROOT}/build}"
ORBSDK_WORK="${ORBSDK_WORK:-${HOME}/.cache}"
ORBSDK_CACHE="${ORBIS_CACHE:-${HOME}/.orbis}"
ORBSDK_CONSOLE="${ORBIS_CONSOLE:-192.168.50.231}"

ORBSDK_LLVM_VERSION="$(awk -F': *' '/^version:/{print $2; exit}' "${ORBSDK_ROOT}/llvm.lock")"
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              ORBSDK_HOSTARCH=macos-arm64 ;;
  Linux/x86_64)              ORBSDK_HOSTARCH=linux-x64 ;;
  Linux/aarch64|Linux/arm64) ORBSDK_HOSTARCH=linux-arm64 ;;
  *)                         ORBSDK_HOSTARCH=unsupported ;;
esac
ORBSDK_LLVM="${ORBSDK_CACHE}/llvm/${ORBSDK_LLVM_VERSION}"
ORBSDK_LLVM_BIN="${ORBSDK_LLVM}/${ORBSDK_HOSTARCH}/bin"
(( ORBSDK_INSTALLED )) && ORBSDK_LLVM_BIN="${ORBSDK_BUILD}/llvm/bin"

ORBSDK_PREFIX="${ORBSDK_BUILD}/prefix"
ORBSDK_SYSROOT="${ORBSDK_BUILD}/sysroot"
ORBSDK_BIN="${ORBSDK_BUILD}/bin"
ORBSDK_MESA_BUILD="${ORBSDK_WORK}/orbsdk-mesa/build"
ORBSDK_PORTLIBS="${ORBSDK_PORTLIBS:-${ORBSDK_BUILD}/portlibs}"

# cmake/orbsdk.cmake and the SDK's tools read the SDK from the environment.
export OO_PS4_TOOLCHAIN="${ORBSDK_SDK}"

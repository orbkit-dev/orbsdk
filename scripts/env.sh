# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# orbsdk's paths, resolved once. Sourced by every script under tests/, scripts/ and abi/; not run.
# Each path has one override variable and a default relative to this checkout. ORB-2.
#
#   ORBSDK_ROOT        this checkout
#   ORBSDK_PORTS       the directory holding it and its sibling checkouts
#   ORBSDK_SDK         OpenOrbis SDK                    override: OO_PS4_TOOLCHAIN
#   ORBSDK_COMPAT      orbis-compat checkout            override: ORBIS_COMPAT_DIR
#   ORBSDK_KIT         orbis-porting-kit checkout       override: ORBIS_KIT_DIR
#   ORBSDK_MESA_SRC    mesa-ps4 checkout                override: ORBIS_MESA_SRC
#   ORBSDK_OPENGOTHIC  OpenGothic checkout              override: OPENGOTHIC_DIR
#   ORBSDK_BUILD       runtimes and prefixes            override: ORBIS_BUILD
#   ORBSDK_WORK        per-product build directories    override: ORBSDK_WORK
#   ORBSDK_LLVM_BIN    the pinned LLVM (llvm.lock)      override: ORBIS_CACHE (holds llvm/)
#   ORBSDK_CONSOLE     the console's address            override: ORBIS_CONSOLE
#
# orbsdk_prefix <abi>   the runtimes prefix for an ABI
# orbsdk_sysroot <abi>  the assembled sysroot for an ABI (scripts/build-sysroot.sh)
# orbsdk_mesa_build <abi>  where tests/mesa/build.sh puts Mesa for an ABI

ORBSDK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ORBSDK_PORTS="$(cd "${ORBSDK_ROOT}/.." && pwd)"

ORBSDK_SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"
ORBSDK_COMPAT="${ORBIS_COMPAT_DIR:-${ORBSDK_PORTS}/orbis-compat}"
ORBSDK_KIT="${ORBIS_KIT_DIR:-${ORBSDK_PORTS}/orbis-porting-kit}"
ORBSDK_MESA_SRC="${ORBIS_MESA_SRC:-${ORBSDK_PORTS}/mesa-ps4}"
ORBSDK_OPENGOTHIC="${OPENGOTHIC_DIR:-${ORBSDK_PORTS}/OpenGothic}"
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

orbsdk_prefix() { printf '%s/prefix-%s' "${ORBSDK_BUILD}" "$1"; }
orbsdk_sysroot() { printf '%s/sysroot-%s' "${ORBSDK_BUILD}" "$1"; }
orbsdk_mesa_build() { printf '%s/orbsdk-mesa-%s/build' "${ORBSDK_WORK}" "$1"; }

# The kit's toolchain file reads these from the environment as well as from -D.
export OO_PS4_TOOLCHAIN="${ORBSDK_SDK}" ORBIS_COMPAT_DIR="${ORBSDK_COMPAT}" ORBIS_KIT_DIR="${ORBSDK_KIT}"

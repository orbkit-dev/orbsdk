# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# orbsdk's paths, resolved once. Sourced by every script under tests/, scripts/ and abi/; not run.
# Each path has one override variable and a default relative to this checkout. ORB-2.
#
# ORBIS_SDK names an installed SDK (an unpacked orbsdk-<version>-<host>, doc-17). When it is set,
# or when this file is itself <root>/share/orbsdk/scripts/env.sh, every build product comes from
# that root: its sysroot, bin/, portlibs/, libexec/liborbispkg and llvm/. ORB-37.
#
#   ORBSDK_TARGET      the console: orbis (PlayStation 4, the default) or prospero (PlayStation 5).
#                      Prospero's build and work directories are prospero/ inside orbis's, so the two
#                      share nothing that is built. decision-29
#   ORBSDK_ROOT        this checkout
#   ORBSDK_PORTS       the directory holding it and its sibling checkouts
#   ORBSDK_SDK         OpenOrbis SDK                    override: OO_PS4_TOOLCHAIN
#   ORBSDK_MESA_SRC    mesa-ps checkout                 override: ORBIS_MESA_SRC
#   ORBSDK_SDL2_SRC    SDL2 checkout (orbis-2.32)       override: ORBIS_SDL2_DIR
#   ORBSDK_LIBORBISPKG_SRC  LibOrbisPkg fork checkout   override: LIBORBISPKG_DIR
#   ORBSDK_SONIC3AIR   sonic3air checkout               override: SONIC3AIR_DIR
#   ORBSDK_RETROARCH   RetroArch checkout               override: RETROARCH_DIR
#   ORBSDK_VKGLCTS     VK-GL-CTS checkout               override: VKGLCTS_DIR
#   ORBSDK_BUILD       runtimes and prefixes            override: ORBIS_BUILD
#   ORBSDK_WORK        per-product build directories    override: ORBSDK_WORK
#   ORBSDK_LLVM_BIN    the pinned LLVM (llvm.lock)      override: ORBIS_CACHE (holds llvm/)
#   ORBSDK_FREEBSD     the pinned FreeBSD source (freebsd.lock), under ORBIS_CACHE
#   ORBSDK_ORBABI      the pinned declarations of Sony's API (orbabi.lock), under ORBIS_CACHE
#   ORBSDK_CONSOLE     the console's address            set by: ORBIS_CONSOLE (no default)
#
#   ORBSDK_PREFIX      the pinned LLVM's runtimes (scripts/build-runtimes.sh)
#   ORBSDK_SYSROOT     the assembled sysroot (scripts/build-sdk.sh)
#   ORBSDK_BIN         orbis-clang, orbis-pkg-config, orbis-cmake, orbis.ini (scripts/build-driver.sh);
#                      prospero-clang and so on for the other target
#   ORBSDK_DEFS        the macros that name the target to a program (decision-30)
#   ORBSDK_MESA_BUILD  Mesa's meson build directory (ports/orbis-mesa.sh)
#   ORBSDK_PORTLIBS    the portlibs prefix (decision-17)  override: ORBSDK_PORTLIBS
#   ORBSDK_TOOLCHAIN   the CMake toolchain file: the installed root's, or this checkout's
#   ORBSDK_PKGTOOL     PkgTool.Core, built from the LibOrbisPkg fork (scripts/build-pkgtool.sh)
#   ORBSDK_FREEBSD_COMMIT  the 12-character commit from freebsd.lock, read once
#   ORBSDK_ORBABI_COMMIT   the same from orbabi.lock
#
# These are shell variables and are not exported: an exported ORBSDK_PORTLIBS is an override, and a child's paths would
# depend on its caller. A caller that needs one exports it by name. ORB-83.

# Only bash and zsh can name the file that they are reading, and every path derives from it.
if [ -n "${BASH_SOURCE:-}" ]; then
  _orbsdk_self="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  # Through eval because ${(%):-%x} is zsh syntax: bash cannot parse the line, only skip it.
  eval '_orbsdk_self="${(%):-%x}"'
else
  printf 'scripts/env.sh: sourced by a shell that cannot name the file it is reading (not bash, not\nzsh), so every orbsdk path would be silently wrong. Source it from bash or zsh.\n' >&2
  return 4 2>/dev/null || exit 4
fi
ORBSDK_ROOT="$(cd "$(dirname "${_orbsdk_self}")/.." && pwd)"
unset _orbsdk_self
ORBSDK_PORTS="$(cd "${ORBSDK_ROOT}/.." && pwd)"

ORBSDK_TARGET="${ORBSDK_TARGET:-orbis}"
case "${ORBSDK_TARGET}" in
  orbis)    ORBSDK_DEFS="-D__PS4__ -DPS4 -DORBIS -D__ORBIS__ -D__ORBSDK__" ;;
  prospero) ORBSDK_DEFS="-D__PROSPERO__ -D__ORBSDK__" ;;
  *) printf 'ORBSDK_TARGET=%s is not a target; use orbis or prospero\n' "${ORBSDK_TARGET}" >&2
     return 2 2>/dev/null || exit 2 ;;
esac

# An installed SDK: this file inside one, or ORBIS_SDK naming one. It overrides, not defaults: an
# installed root reads nothing from OO_PS4_TOOLCHAIN or ORBIS_BUILD.
[[ -f ${ORBSDK_ROOT}/.orbsdk-installed ]] && ORBIS_SDK="$(cd "${ORBSDK_ROOT}/../.." && pwd)"
ORBSDK_INSTALLED=0
if [[ -n ${ORBIS_SDK:-} ]]; then
  if [[ ! -f ${ORBIS_SDK}/share/orbsdk/.orbsdk-installed ]]; then
    printf 'ORBIS_SDK=%s is not an installed orbsdk\n' "${ORBIS_SDK}" >&2
    return 4 2>/dev/null || exit 4
  fi
  if [[ ${ORBSDK_TARGET} != orbis ]]; then
    printf 'ORBIS_SDK=%s is an SDK for orbis, and ORBSDK_TARGET is %s\n' "${ORBIS_SDK}" "${ORBSDK_TARGET}" >&2
    return 4 2>/dev/null || exit 4
  fi
  ORBSDK_INSTALLED=1
  ORBIS_SDK="$(cd "${ORBIS_SDK}" && pwd)"
  ORBIS_BUILD="${ORBIS_SDK}"
  # Does not exist, on purpose: an installed SDK uses nothing from OpenOrbis, not even a copy in the home directory.
  OO_PS4_TOOLCHAIN="${ORBIS_SDK}/libexec/openorbis"
fi

ORBSDK_SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"
ORBSDK_MESA_SRC="${ORBIS_MESA_SRC:-${ORBSDK_PORTS}/mesa-ps}"
ORBSDK_SDL2_SRC="${ORBIS_SDL2_DIR:-${ORBSDK_PORTS}/SDL2}"
ORBSDK_LIBORBISPKG_SRC="${LIBORBISPKG_DIR:-${ORBSDK_PORTS}/LibOrbisPkg}"
ORBSDK_SONIC3AIR="${SONIC3AIR_DIR:-${ORBSDK_PORTS}/sonic3air}"
ORBSDK_RETROARCH="${RETROARCH_DIR:-${ORBSDK_PORTS}/RetroArch}"
ORBSDK_VKGLCTS="${VKGLCTS_DIR:-${ORBSDK_PORTS}/VK-GL-CTS}"
ORBSDK_BUILD="${ORBIS_BUILD:-${ORBSDK_ROOT}/build}"
ORBSDK_WORK="${ORBSDK_WORK:-${HOME}/.cache}"
# Not appended twice: a parent that exports ORBSDK_WORK passes a path that already has it.
if [[ ${ORBSDK_TARGET} != orbis ]]; then
  [[ ${ORBSDK_BUILD} == */"${ORBSDK_TARGET}" ]] || ORBSDK_BUILD="${ORBSDK_BUILD}/${ORBSDK_TARGET}"
  [[ ${ORBSDK_WORK} == */"${ORBSDK_TARGET}" ]] || ORBSDK_WORK="${ORBSDK_WORK}/${ORBSDK_TARGET}"
fi
ORBSDK_CACHE="${ORBIS_CACHE:-${HOME}/.orbis}"
ORBSDK_CONSOLE="${ORBIS_CONSOLE:-}"

# An empty version in a path is not an error by itself: the build would use the host's clang. So a missing lock stops here.
_orbsdk_lock() { # _orbsdk_lock <file> <awk program> <what>
  local v
  [ -r "${ORBSDK_ROOT}/$1" ] || { printf 'scripts/env.sh: no %s at %s\n' "$1" "${ORBSDK_ROOT}/$1" >&2; return 4; }
  v="$(awk -F': *' "$2" "${ORBSDK_ROOT}/$1")"
  [ -n "${v}" ] || { printf 'scripts/env.sh: %s has no %s\n' "$1" "$3" >&2; return 4; }
  printf '%s' "${v}"
}
ORBSDK_LLVM_VERSION="$(_orbsdk_lock llvm.lock '/^version:/{print $2; exit}' version)" \
  || { unset -f _orbsdk_lock; return 4 2>/dev/null || exit 4; }
ORBSDK_FREEBSD_COMMIT="$(_orbsdk_lock freebsd.lock '/^commit:/{print substr($2,1,12); exit}' commit)" \
  || { unset -f _orbsdk_lock; return 4 2>/dev/null || exit 4; }
ORBSDK_ORBABI_COMMIT="$(_orbsdk_lock orbabi.lock '/^commit:/{print substr($2,1,12); exit}' commit)" \
  || { unset -f _orbsdk_lock; return 4 2>/dev/null || exit 4; }
# What a script gives to nix, as in: nix develop "${ORBSDK_NIXPKGS}#mesa". An installed SDK builds nothing with it.
ORBSDK_NIXPKGS=""
if (( ! ORBSDK_INSTALLED )); then
  ORBSDK_NIXPKGS="$(_orbsdk_lock nixpkgs.lock '/^commit:/{print $2; exit}' commit)" \
    || { unset -f _orbsdk_lock; return 4 2>/dev/null || exit 4; }
  ORBSDK_NIXPKGS="github:NixOS/nixpkgs/${ORBSDK_NIXPKGS}"
fi
unset -f _orbsdk_lock
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              ORBSDK_HOSTARCH=macos-arm64 ;;
  Linux/x86_64)              ORBSDK_HOSTARCH=linux-x64 ;;
  Linux/aarch64|Linux/arm64) ORBSDK_HOSTARCH=linux-arm64 ;;
  *)                         ORBSDK_HOSTARCH=unsupported ;;
esac
ORBSDK_LLVM="${ORBSDK_CACHE}/llvm/${ORBSDK_LLVM_VERSION}"
ORBSDK_FREEBSD="${ORBSDK_CACHE}/src/freebsd-${ORBSDK_FREEBSD_COMMIT}"
ORBSDK_ORBABI="${ORBSDK_CACHE}/src/orbabi-${ORBSDK_ORBABI_COMMIT}"
ORBSDK_LLVM_BIN="${ORBSDK_LLVM}/${ORBSDK_HOSTARCH}/bin"
(( ORBSDK_INSTALLED )) && ORBSDK_LLVM_BIN="${ORBSDK_BUILD}/llvm/bin"

ORBSDK_PREFIX="${ORBSDK_BUILD}/prefix"
ORBSDK_SYSROOT="${ORBSDK_BUILD}/sysroot"
ORBSDK_BIN="${ORBSDK_BUILD}/bin"
ORBSDK_MESA_BUILD="${ORBSDK_WORK}/orbsdk-mesa/build"
ORBSDK_PORTLIBS="${ORBSDK_PORTLIBS:-${ORBSDK_BUILD}/portlibs}"
# An installed SDK carries it at the same relative path, so one line serves both.
ORBSDK_PKGTOOL="${ORBSDK_BUILD}/libexec/liborbispkg/PkgTool.Core"
ORBSDK_TOOLCHAIN="${ORBSDK_ROOT}/cmake/orbsdk.cmake"
(( ORBSDK_INSTALLED )) && ORBSDK_TOOLCHAIN="${ORBIS_SDK}/share/orbsdk/cmake/orbsdk.cmake"

# cmake/orbsdk.cmake and the SDK's tools read the SDK from the environment.
export OO_PS4_TOOLCHAIN="${ORBSDK_SDK}"

# The comment at the top of a script, without its licence lines, is the script's help.
orbsdk_usage() { # orbsdk_usage <script>
  awk 'NR==1 && /^#!/ {next} !/^#/ {exit} /Copyright|SPDX/ {next} {sub(/^# ?/, ""); if (seen || NF) {print; seen=1}}' "$1"
}

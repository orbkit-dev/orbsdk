#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build PkgTool.Core, the one host tool tools/make-pkg.sh still runs (pkg_build), from orbsdk's own
# LibOrbisPkg fork at a pinned commit, natively for this host. ORB-79.3.2.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   scripts/build-pkgtool.sh
#
# Output: <build>/libexec/liborbispkg/{PkgTool.Core,NOTICE and the licence texts}, which package-sdk.sh ships
# as it stands.
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

[[ $# -eq 0 ]] || { sed -n '10p' "$0" >&2; exit 2; }
die()        { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

# LibOrbisPkg v0.2 (upstream 72370ca) and a retarget to .NET 10. Its packages are byte-identical to the release's; measure
# that again when the pin moves.
FORK="https://github.com/orbis-ports/LibOrbisPkg.git"
FORK_BRANCH=orbsdk   # tests/pins/check.sh looks for the pin on it
PIN=2fa9c8894cf60690e27b8e884d322bd84d1291a4
SRC="${ORBSDK_LIBORBISPKG_SRC}"
OUT="${ORBSDK_BUILD}/libexec/liborbispkg"
WORK="${ORBSDK_WORK}/orbsdk-liborbispkg"

[[ -f ${SRC}/PkgTool.Core/PkgTool.Core.csproj ]] \
  || incomplete "no LibOrbisPkg checkout at ${SRC}; git clone ${FORK} there (or set LIBORBISPKG_DIR)"
head="$(git -C "${SRC}" rev-parse HEAD 2>/dev/null || true)"
[[ ${head} == "${PIN}" ]] \
  || die "${SRC} is at ${head:-no commit}, and the pin is ${PIN}. git -C ${SRC} checkout ${PIN}, or move the pin here after measuring that packages are still byte-identical"
[[ -z "$(git -C "${SRC}" status --porcelain --untracked-files=no)" ]] \
  || die "${SRC} has uncommitted changes, so what gets built is not the pinned commit"

# Microsoft's .NET SDK, and not nixpkgs': a program from that one loads libraries from /nix, which other computers do not have.
DOTNET_VERSION=10.0.404
case "${ORBSDK_HOSTARCH}" in
  macos-arm64) RID=osx-arm64;   SHA256=acf7ebe726a030fa3d2bd03b06196971bd9ef123c579b9345d380bc0ef0d4e44 ;;
  linux-x64)   RID=linux-x64;   SHA256=c0610757a818fde4b960d27a0ac421f273068a05dc5ec7abafc01dbf84e9cb4d ;;
  linux-arm64) RID=linux-arm64; SHA256=dcc820a4277ab6bb3f648c609d86f2a7912ba9a3d166545e7b95dff419c12f0f ;;
  *) incomplete "no .NET SDK is pinned for $(uname -s)/$(uname -m)" ;;
esac
RUNTIME="$("${ORBSDK_ROOT}/scripts/fetch-release.sh" "dotnet-sdk-${DOTNET_VERSION}-${RID}" \
  "https://builds.dotnet.microsoft.com/dotnet/Sdk/${DOTNET_VERSION}/dotnet-sdk-${DOTNET_VERSION}-${RID}.tar.gz" "${SHA256}")" || exit $?
# .NET stops without ICU, which a small Linux does not have: the SDK gets the variable, and the program the option.
export DOTNET_ROOT="${RUNTIME}" DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1

printf 'tree     %s (%s)\n' "${SRC}" "${PIN:0:12}"
printf 'target   %s\n' "${RID}"
rm -rf "${WORK}" "${OUT}"
mkdir -p "${WORK}" "${OUT}"
# --artifacts-path keeps obj/ and bin/ out of the fork's checkout.
DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 \
  "${RUNTIME}/dotnet" publish "${SRC}/PkgTool.Core/PkgTool.Core.csproj" -c Release -r "${RID}" \
    --self-contained true -p:PublishSingleFile=true -p:DebugType=none -p:InvariantGlobalization=true --artifacts-path "${WORK}" -o "${WORK}/publish" \
    > "${WORK}.log" 2>&1 \
  || { { grep -E '(^| )error[ :]' "${WORK}.log" || tail -5 "${WORK}.log"; } | head -10 >&2; die "dotnet publish failed; see ${WORK}.log"; }

[[ -x ${WORK}/publish/PkgTool.Core ]] || die "dotnet publish produced no PkgTool.Core"
cp "${WORK}/publish/PkgTool.Core" "${OUT}/PkgTool.Core"
cp "${SRC}/LICENSE.txt" "${OUT}/LICENSE.txt"
cp "${ORBSDK_ROOT}/toolchain/licenses/GPL-3.0.txt" "${OUT}/"
cp "${RUNTIME}/LICENSE.txt" "${OUT}/LICENSE-dotnet.txt" && cp "${RUNTIME}/ThirdPartyNotices.txt" "${OUT}/NOTICES-dotnet.txt" \
  || die "no licence texts of .NET at ${RUNTIME:-an unknown place}"
cat > "${OUT}/NOTICE" <<EOF
PkgTool.Core is LibOrbisPkg's command-line packaging tool, LGPL-3.0: LICENSE.txt, with GPL-3.0.txt, to which
it refers. The program contains the .NET runtime, MIT: LICENSE-dotnet.txt, and NOTICES-dotnet.txt for what is in it.

Built by orbsdk's scripts/build-pkgtool.sh for ${RID}, self-contained, from
  ${FORK} (https://github.com/orbis-ports/LibOrbisPkg)
  commit ${PIN}, branch orbsdk
which is upstream https://github.com/maxton/LibOrbisPkg at v0.2 (72370ca) with its target framework
moved to net10.0. That repository is the corresponding source.

orbsdk runs this program to write a .pkg and links nothing from it. A package it writes carries only
the files it was given, so the package is not under this licence.
EOF
file -b "${OUT}/PkgTool.Core" | grep -qE 'arm64|x86-64|x86_64|aarch64' \
  || die "the built PkgTool.Core is not a native executable: $(file -b "${OUT}/PkgTool.Core")"
! LC_ALL=C grep -qaF /nix/store "${OUT}/PkgTool.Core" || die "PkgTool.Core needs files in /nix"
printf 'ok       %s (%s, %s)\n' "${OUT}/PkgTool.Core" "$(file -b "${OUT}/PkgTool.Core" | cut -d, -f1)" \
  "$(du -h "${OUT}/PkgTool.Core" | cut -f1)"

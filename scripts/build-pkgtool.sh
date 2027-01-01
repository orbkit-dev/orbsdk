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

case "$(uname -s)/$(uname -m)" in
  Darwin/arm64)              RID=osx-arm64 ;;
  Darwin/x86_64)             RID=osx-x64 ;;
  Linux/x86_64)              RID=linux-x64 ;;
  Linux/aarch64|Linux/arm64) RID=linux-arm64 ;;
  *) incomplete "no .NET runtime identifier for $(uname -s)/$(uname -m)" ;;
esac

# .NET 10 is an LTS release. A dotnet already on PATH is used only if it has a 10.x SDK; otherwise
# nix supplies one, the way Mesa's host build tools come from nixpkgs.
DOTNET=()
if command -v dotnet >/dev/null && dotnet --list-sdks 2>/dev/null | grep -q '^10\.'; then
  DOTNET=(dotnet)
elif command -v nix >/dev/null; then
  DOTNET=(nix shell "${ORBSDK_NIXPKGS}#dotnet-sdk_10" --command dotnet)
else
  incomplete "no .NET 10 SDK: install one, or install nix (orbsdk takes it from nixpkgs#dotnet-sdk_10)"
fi

printf 'tree     %s (%s)\n' "${SRC}" "${PIN:0:12}"
printf 'target   %s\n' "${RID}"
rm -rf "${WORK}" "${OUT}"
mkdir -p "${WORK}" "${OUT}"
# --artifacts-path keeps obj/ and bin/ out of the fork's checkout.
DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 \
  "${DOTNET[@]}" publish "${SRC}/PkgTool.Core/PkgTool.Core.csproj" -c Release -r "${RID}" \
    --self-contained true -p:PublishSingleFile=true -p:DebugType=none --artifacts-path "${WORK}" -o "${WORK}/publish" \
    > "${WORK}.log" 2>&1 \
  || { grep -E ' error ' "${WORK}.log" | head -10 >&2; die "dotnet publish failed; see ${WORK}.log"; }

[[ -x ${WORK}/publish/PkgTool.Core ]] || die "dotnet publish produced no PkgTool.Core"
cp "${WORK}/publish/PkgTool.Core" "${OUT}/PkgTool.Core"
cp "${SRC}/LICENSE.txt" "${OUT}/LICENSE.txt"
cp "${ORBSDK_ROOT}/toolchain/licenses/GPL-3.0.txt" "${OUT}/"
RUNTIME="$("${DOTNET[@]}" --list-sdks | sed -n 's/^10\..*\[\(.*\)\/sdk\]$/\1/p' | head -1)"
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
printf 'ok       %s (%s, %s)\n' "${OUT}/PkgTool.Core" "$(file -b "${OUT}/PkgTool.Core" | cut -d, -f1)" \
  "$(du -h "${OUT}/PkgTool.Core" | cut -f1)"

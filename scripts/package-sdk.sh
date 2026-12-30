#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Package the SDK as one artifact: <build>/dist/orbsdk-<version>-<host>.tar.zst. ORB-16.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
#   scripts/package-sdk.sh
#
# The artifact is an installed root (doc-17): the sysroot, bin/ with orbis-clang and its config
# files, share/orbsdk with the CMake integration, the program runtime sources and the tools, and
# libexec/liborbispkg with PkgTool.Core built from orbsdk's LibOrbisPkg fork (ORB-79.3.2). Not LLVM: install.sh inside the
# artifact fetches the pinned release (llvm.lock). The same inputs give the same bytes: names are
# sorted, owners and times are fixed.
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

[[ $# -eq 0 ]] || { sed -n '9p' "$0" >&2; exit 2; }
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

(( ! ORBSDK_INSTALLED )) || die "ORBIS_SDK is set or this is an installed SDK; package from a checkout"
[[ ${ORBSDK_TARGET} == orbis ]] || incomplete "the ${ORBSDK_TARGET} SDK cannot be packaged until it can link a program (ORB-99, ORB-100)"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot && -x ${ORBSDK_BIN}/orbis-clang && -s ${ORBSDK_SYSROOT}/sce_module/libc.prx ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
command -v zstd >/dev/null || incomplete "zstd is not on PATH"
[[ -x ${ORBSDK_PKGTOOL} && -f $(dirname "${ORBSDK_PKGTOOL}")/NOTICE ]] \
  || incomplete "no PkgTool.Core at ${ORBSDK_PKGTOOL}; run scripts/build-pkgtool.sh"

VERSION="$(tr -d '[:space:]' < "${ORBSDK_ROOT}/VERSION")"
NAME="orbsdk-${VERSION}-${ORBSDK_HOSTARCH}"
DIST="${ORBSDK_BUILD}/dist"
STAGE="${DIST}/${NAME}"
rm -rf "${STAGE}" "${DIST}/${NAME}.tar.zst"
mkdir -p "${STAGE}/share/orbsdk/runtime" "${STAGE}/share/orbsdk/tools" "${STAGE}/share/orbsdk/scripts" \
         "${STAGE}/libexec"

# --- the build products ------------------------------------------------------------------------
cp -R "${ORBSDK_SYSROOT}" "${STAGE}/sysroot"
cp -R "${ORBSDK_BIN}" "${STAGE}/bin"
# The portlibs built on this sysroot (decision-17): Mesa, SDL2, zlib, FreeType. ORBSDK_PORTLIBS still
# overrides. Each carries its own licence under share/licenses, which is how FreeType's obligation is met
# in the shipped archive (ORB-89, decision-28).
"${ORBSDK_ROOT}/tools/orbis-portlib.sh" check --all >&2 \
  || incomplete "the portlibs are missing or were built on another sysroot; run tools/orbis-portlib.sh build --all"
cp -R "${ORBSDK_PORTLIBS}" "${STAGE}/portlibs"
rm "${STAGE}/bin/llvm"; ln -s ../llvm "${STAGE}/bin/llvm"   # install.sh puts the LLVM at <root>/llvm
# ⚠ AND NOT THE WRAPPER FOR THE TOOL orbis-elf REPLACED. orbis-create-fself stays in the checkout
# because tests/orbis-elf/check.sh byte-compares against it, which is the only guard that would catch
# orbis-elf drifting; it must not reach the archive, where the binary behind it no longer travels
# (ORB-26 AC3).
rm -f "${STAGE}/bin/orbis-create-fself"

# --- share/orbsdk: what cmake/orbsdk.cmake and the tools find beside themselves -----------------
S="${STAGE}/share/orbsdk"
cp -R "${ORBSDK_ROOT}/cmake" "${S}/cmake"
cp -R "${ORBSDK_ROOT}/runtime/ps4-app" "${ORBSDK_ROOT}/runtime/vkloader" "${ORBSDK_ROOT}/runtime/x11" "${S}/runtime/"
"${ORBSDK_ROOT}/scripts/fetch-x11.sh" >&2
cp -R "${ORBSDK_BUILD}/x11/include" "${ORBSDK_BUILD}/x11/licenses" "${S}/runtime/x11/"
cp "${ORBSDK_ROOT}"/tools/{make-pkg.sh,gen-icon0.py,deploy.sh,logs.sh,orbis-elf.py,orbis-nids.py} "${S}/tools/"
# orbis-elf.py imports the NID readers from tools/nids and reads the database from ../nids, the same
# two relative paths it uses in a checkout (ORB-26, ORB-12).
#
# ⚠ WITHOUT __pycache__, AND THAT IS NOT TIDINESS. A .pyc records the absolute path of the .py it was
# compiled from, so shipping one puts this checkout's path inside the archive and tests/sdk/check.sh
# fails with "the installed SDK names this checkout". It is also a reproducibility hazard: whether the
# directory has been imported from at all decides what the archive contains.
mkdir -p "${S}/tools/nids"
cp "${ORBSDK_ROOT}"/tools/nids/*.py "${S}/tools/nids/"
cp -R "${ORBSDK_ROOT}/nids" "${S}/nids"; rm -rf "${S}/nids/prospero"   # this archive is the PS4's
cp "${ORBSDK_ROOT}/scripts/env.sh" "${S}/scripts/"
# freebsd.lock and orbabi.lock travel too: env.sh reads the commits out of them, and an
# installed root that has no copy makes awk complain on every source (ORB-58).
cp "${ORBSDK_ROOT}/llvm.lock" "${ORBSDK_ROOT}/freebsd.lock" "${ORBSDK_ROOT}/orbabi.lock" "${ORBSDK_ROOT}/VERSION" "${ORBSDK_ROOT}/LICENSE" "${S}/"
: > "${S}/.orbsdk-installed"

# --- libexec/liborbispkg: PkgTool.Core, built by orbsdk ------------------------------------------
#
# ⚠ THERE IS NO libexec/openorbis ANY MORE, and with it the last file this archive took from the
# predecessor SDK's tree goes (ORB-79.3.2). create-fself, create-gp4 and readoelf went in ORB-26, the two
# sce_module .prx in ORB-79.4, and PkgTool.Core now — which was never OpenOrbis's code: it is LibOrbisPkg,
# LGPL-3.0, which that toolchain shipped unmodified. scripts/build-pkgtool.sh builds it from
# git@github.com:orbis-ports/LibOrbisPkg.git at a pinned commit, and its NOTICE names that repository as
# the corresponding source. orbsdk runs it and links nothing from it.
cp -R "$(dirname "${ORBSDK_PKGTOOL}")" "${STAGE}/libexec/liborbispkg"

cp "${ORBSDK_ROOT}/toolchain/install.sh" "${STAGE}/install.sh"

# --- the archive: sorted, owned by 0:0, dated by the commit ---------------------------------------
EPOCH="$(git -C "${ORBSDK_ROOT}" log -1 --format=%ct 2>/dev/null || echo 0)"
python3 - "${DIST}" "${NAME}" "${EPOCH}" <<'PY' | zstd -q -19 -T0 -o "${DIST}/${NAME}.tar.zst" || die "archive failed"
import os, sys, tarfile
dist, name, epoch = sys.argv[1], sys.argv[2], int(sys.argv[3])
out = tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.PAX_FORMAT)
def add(rel):
    path = os.path.join(dist, rel)
    ti = out.gettarinfo(path, rel)
    ti.uid = ti.gid = 0; ti.uname = ti.gname = ""; ti.mtime = epoch
    ti.mode = 0o755 if (ti.isdir() or ti.mode & 0o111) else 0o644
    ti.pax_headers = {}
    if ti.isfile():
        with open(path, "rb") as f: out.addfile(ti, f)
    else:
        out.addfile(ti)
    if ti.isdir() and not os.path.islink(path):
        for c in sorted(os.listdir(path)): add(os.path.join(rel, c))
add(name)
out.close()
PY
printf 'ok       %s (%s)\n' "${DIST}/${NAME}.tar.zst" "$(du -h "${DIST}/${NAME}.tar.zst" | cut -f1)"

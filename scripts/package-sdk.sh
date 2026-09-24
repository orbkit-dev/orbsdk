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
# libexec/openorbis with the one OpenOrbis tool packaging still needs (PkgTool.Core; ORB-79.3). Not LLVM: install.sh inside the
# artifact fetches the pinned release (llvm.lock). The same inputs give the same bytes: names are
# sorted, owners and times are fixed.
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

[[ $# -eq 0 ]] || { sed -n '9p' "$0" >&2; exit 2; }
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

(( ! ORBSDK_INSTALLED )) || die "ORBIS_SDK is set or this is an installed SDK; package from a checkout"
[[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot && -x ${ORBSDK_BIN}/orbis-clang ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
command -v zstd >/dev/null || incomplete "zstd is not on PATH"
case "${ORBSDK_HOSTARCH}" in
  macos-*) OO_HOST=macos ;;
  linux-*) OO_HOST=linux ;;
  *) incomplete "no package for host ${ORBSDK_HOSTARCH}" ;;
esac
# PkgTool.Core is the only thing left that comes from here (ORB-79.3 is replacing it), so that is what
# the probe looks for — not src/modules/libc.prx, which orbsdk stopped taking in ORB-79.4.
[[ -x ${ORBSDK_SDK}/bin/${OO_HOST}/PkgTool.Core ]] || incomplete "no OpenOrbis PkgTool.Core at ${ORBSDK_SDK}/bin/${OO_HOST}"

VERSION="$(tr -d '[:space:]' < "${ORBSDK_ROOT}/VERSION")"
NAME="orbsdk-${VERSION}-${ORBSDK_HOSTARCH}"
DIST="${ORBSDK_BUILD}/dist"
STAGE="${DIST}/${NAME}"
rm -rf "${STAGE}" "${DIST}/${NAME}.tar.zst"
mkdir -p "${STAGE}/share/orbsdk/runtime" "${STAGE}/share/orbsdk/tools" "${STAGE}/share/orbsdk/scripts" \
         "${STAGE}/libexec/openorbis/bin"

# --- the build products ------------------------------------------------------------------------
cp -R "${ORBSDK_SYSROOT}" "${STAGE}/sysroot"
cp -R "${ORBSDK_BIN}" "${STAGE}/bin"
# The portlibs built on this sysroot (decision-17): Mesa, SDL2, zlib, FreeType. ORBSDK_PORTLIBS still
# overrides. Each carries its own licence under share/licenses, which is how FreeType's obligation is met
# in the shipped archive (ORB-89, decision-28).
[[ -d ${ORBSDK_PORTLIBS}/lib ]] || incomplete "no portlibs; run tools/orbis-portlib.sh build --all"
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
cp -R "${ORBSDK_ROOT}/runtime/ps4-app" "${ORBSDK_ROOT}/runtime/vkloader" "${S}/runtime/"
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
cp -R "${ORBSDK_ROOT}/nids" "${S}/nids"
cp "${ORBSDK_ROOT}/scripts/env.sh" "${S}/scripts/"
# freebsd.lock travels too: env.sh reads the commit out of it to name the source cache, and an
# installed root that has no copy makes awk complain on every source (ORB-58).
cp "${ORBSDK_ROOT}/llvm.lock" "${ORBSDK_ROOT}/freebsd.lock" "${ORBSDK_ROOT}/VERSION" "${ORBSDK_ROOT}/LICENSE" "${S}/"
: > "${S}/.orbsdk-installed"

# --- libexec/openorbis: PkgTool.Core, and nothing else -------------------------------------------
#
# ⚠ WHAT IS NO LONGER HERE, AND WHY THAT IS THE POINT OF ORB-26. create-fself, create-gp4 and
# readoelf used to travel in this directory. They are GPL-3.0-only Go binaries whose source the
# upstream tarball does not carry, so shipping them meant shipping an object without its source and
# answering for it (the obligation was doc-27's "obligation 2"; build/sysroot/NOTICE.md is the authority
# for what this archive actually redistributes). tools/orbis-elf.py does all three
# jobs now, so the obligation ends by the files not being here - not by a written offer.
#
# ⚠ AND THE TWO .prx MODULES ARE NO LONGER HERE EITHER, since ORB-79.4. They were GPL-3.0 and were
# copied into every .pkg unmodified, which made them the last OpenOrbis binaries inside something this
# SDK ships to a console. runtime/sce-module/stub.c builds orbsdk's own, staged into the sysroot as
# sce_module/, and a package built with them ran the whole G1 smoke test on hardware 2026-09-23.
#
# What remains is not GPL by accident: PkgTool.Core is LibOrbisPkg, LGPL-3.0, correctly noticed
# upstream, and orbsdk runs it rather than linking it. Replacing it is ORB-79.3.
mkdir -p "${STAGE}/libexec/openorbis/bin/${OO_HOST}"
for f in "${ORBSDK_SDK}/bin/${OO_HOST}"/*; do
  case "$(basename "${f}")" in
    create-fself|create-fself-macos|create-gp4|readoelf) continue ;;
  esac
  cp -R "${f}" "${STAGE}/libexec/openorbis/bin/${OO_HOST}/"
done
cp "${ORBSDK_SDK}/LICENSE" "${STAGE}/libexec/openorbis/LICENSE"
cat > "${STAGE}/libexec/openorbis/NOTICE" <<EOF
Taken unmodified from the OpenOrbis PS4 Toolchain ($(grep -m1 -oE 'v[0-9]+\.[0-9]+\.[0-9]+' "${ORBSDK_SDK}/CHANGELOG.md")).

bin/${OO_HOST}/ is LibOrbisPkg's PkgTool.Core and its libraries, LGPL-3.0-only; bin/${OO_HOST}/LICENSE.txt
beside them is that grant. orbsdk runs it and links nothing from it (decision-7).

Deliberately absent, each replaced rather than offered: create-fself, create-gp4 and readoelf, which
tools/orbis-elf.py does the work of (ORB-26), and src/modules/libc.prx and libSceFios2.prx, the two
GPL-3.0 modules a package used to carry, which runtime/sce-module now builds as orbsdk's own (ORB-79.4).
So no GPL-3.0 object ships here at all.
EOF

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

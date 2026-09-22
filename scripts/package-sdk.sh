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
# libexec/openorbis with the OpenOrbis tools packaging still needs. Not LLVM: install.sh inside the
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
[[ -d ${ORBSDK_SDK}/bin/${OO_HOST} && -f ${ORBSDK_SDK}/src/modules/libc.prx ]] || incomplete "no OpenOrbis SDK at ${ORBSDK_SDK}"

VERSION="$(tr -d '[:space:]' < "${ORBSDK_ROOT}/VERSION")"
NAME="orbsdk-${VERSION}-${ORBSDK_HOSTARCH}"
DIST="${ORBSDK_BUILD}/dist"
STAGE="${DIST}/${NAME}"
rm -rf "${STAGE}" "${DIST}/${NAME}.tar.zst"
mkdir -p "${STAGE}/share/orbsdk/runtime" "${STAGE}/share/orbsdk/tools" "${STAGE}/share/orbsdk/scripts" \
         "${STAGE}/libexec/openorbis/bin" "${STAGE}/libexec/openorbis/src/modules"

# --- the build products ------------------------------------------------------------------------
cp -R "${ORBSDK_SYSROOT}" "${STAGE}/sysroot"
cp -R "${ORBSDK_BIN}" "${STAGE}/bin"
# The portlibs built on this sysroot (decision-17): Mesa, SDL2, zlib. ORBSDK_PORTLIBS still overrides.
[[ -d ${ORBSDK_PORTLIBS}/lib ]] || incomplete "no portlibs; run tools/orbis-portlib.sh build --all"
cp -R "${ORBSDK_PORTLIBS}" "${STAGE}/portlibs"
rm "${STAGE}/bin/llvm"; ln -s ../llvm "${STAGE}/bin/llvm"   # install.sh puts the LLVM at <root>/llvm

# --- share/orbsdk: what cmake/orbsdk.cmake and the tools find beside themselves -----------------
S="${STAGE}/share/orbsdk"
cp -R "${ORBSDK_ROOT}/cmake" "${S}/cmake"
cp -R "${ORBSDK_ROOT}/runtime/ps4-app" "${ORBSDK_ROOT}/runtime/vkloader" "${S}/runtime/"
cp "${ORBSDK_ROOT}"/tools/{make-pkg.sh,gen-icon0.py,deploy.sh,logs.sh} "${S}/tools/"
cp "${ORBSDK_ROOT}/scripts/env.sh" "${S}/scripts/"
# freebsd.lock travels too: env.sh reads the commit out of it to name the source cache, and an
# installed root that has no copy makes awk complain on every source (ORB-58).
cp "${ORBSDK_ROOT}/llvm.lock" "${ORBSDK_ROOT}/freebsd.lock" "${ORBSDK_ROOT}/VERSION" "${ORBSDK_ROOT}/LICENSE" "${S}/"
: > "${S}/.orbsdk-installed"

# --- libexec/openorbis: create-fself, create-gp4, PkgTool.Core and the two modules a package ships -
cp -R "${ORBSDK_SDK}/bin/${OO_HOST}" "${STAGE}/libexec/openorbis/bin/${OO_HOST}"
cp "${ORBSDK_SDK}/src/modules/libc.prx" "${ORBSDK_SDK}/src/modules/libSceFios2.prx" "${STAGE}/libexec/openorbis/src/modules/"
cp "${ORBSDK_SDK}/LICENSE" "${STAGE}/libexec/openorbis/LICENSE"
cat > "${STAGE}/libexec/openorbis/NOTICE" <<EOF
Taken unmodified from the OpenOrbis PS4 Toolchain ($(grep -m1 -oE 'v[0-9]+\.[0-9]+\.[0-9]+' "${ORBSDK_SDK}/CHANGELOG.md")),
GPL-3.0 (LICENSE here): bin/${OO_HOST}/ and src/modules/libc.prx, libSceFios2.prx. orbsdk runs these tools
and copies the two modules into a package; it links none of them (decision-7).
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

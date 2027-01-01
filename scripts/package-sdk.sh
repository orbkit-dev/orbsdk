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

[[ $# -eq 0 ]] || { orbsdk_usage "$0" >&2; exit 2; }
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

(( ! ORBSDK_INSTALLED )) || die "ORBIS_SDK is set or this is an installed SDK; package from a checkout"
[[ ${ORBSDK_TARGET} == orbis ]] || die "one archive has both consoles; run this without ORBSDK_TARGET"
for t in orbis prospero; do
  b="${ORBSDK_BUILD}"; [[ ${t} == orbis ]] || b+="/${t}"
  [[ -f ${b}/sysroot/.orbsdk-sysroot && -x ${b}/bin/${t}-clang && -s ${b}/sysroot/sce_module/libc.prx ]] \
    || incomplete "no sysroot for ${t}; run ORBSDK_TARGET=${t} scripts/build-sdk.sh"
  # Each portlib has its licence under share/licenses. decision-28.
  env -u ORBSDK_PORTLIBS ORBSDK_TARGET="${t}" "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check --all --pinned >&2 \
    || incomplete "${t}'s portlibs are missing, or not built on its sysroot from the pinned sources; run ORBSDK_TARGET=${t} tools/orbis-portlib.sh build --all"
done
command -v zstd >/dev/null || incomplete "zstd is not on PATH"
[[ -x ${ORBSDK_PKGTOOL} && -f $(dirname "${ORBSDK_PKGTOOL}")/NOTICE ]] \
  || incomplete "no PkgTool.Core at ${ORBSDK_PKGTOOL}; run scripts/build-pkgtool.sh"

VERSION="$(tr -d '[:space:]' < "${ORBSDK_ROOT}/VERSION")"
NAME="orbsdk-${VERSION}-${ORBSDK_HOSTARCH}"
DIST="${ORBSDK_BUILD}/dist"
STAGE="${DIST}/${NAME}"
rm -rf "${STAGE}" "${DIST}/${NAME}.tar.zst"
mkdir -p "${STAGE}/share/orbsdk/runtime" "${STAGE}/share/orbsdk/tools" "${STAGE}/share/orbsdk/scripts" \
         "${STAGE}/libexec" "${STAGE}/prospero/share"

# --- the build products ------------------------------------------------------------------------
# The PlayStation 4's at the root, the PlayStation 5's in prospero/, as in the build directory (decision-29).
for d in . prospero; do
  for part in sysroot bin portlibs; do cp -R "${ORBSDK_BUILD}/${d}/${part}" "${STAGE}/${d}/${part}"; done
  rm "${STAGE}/${d}/bin/llvm"
done
ln -s ../llvm "${STAGE}/bin/llvm"   # install.sh puts the LLVM at <root>/llvm
ln -s ../../llvm "${STAGE}/prospero/bin/llvm"
ln -s ../../share/orbsdk "${STAGE}/prospero/share/orbsdk"
cp "${ORBSDK_ROOT}/toolchain/new" "${STAGE}/bin/orbis-new"

# --- share/orbsdk: what cmake/orbsdk.cmake and the tools find beside themselves -----------------
S="${STAGE}/share/orbsdk"
cp -R "${ORBSDK_ROOT}/cmake" "${S}/cmake"
cp -R "${ORBSDK_ROOT}/runtime/ps4-app" "${ORBSDK_ROOT}/runtime/vkloader" "${ORBSDK_ROOT}/runtime/x11" "${S}/runtime/"
"${ORBSDK_ROOT}/scripts/fetch-x11.sh" >&2
cp -R "${ORBSDK_BUILD}/x11/include" "${ORBSDK_BUILD}/x11/licenses" "${S}/runtime/x11/"
cp "${ORBSDK_ROOT}"/tools/{orbis-new.sh,make-pkg.sh,gen-icon0.py,deploy.sh,logs.sh,orbis-elf.py,orbis-nids.py} "${S}/tools/"
# No __pycache__: a .pyc has the path of this checkout in it.
mkdir -p "${S}/tools/nids"
cp "${ORBSDK_ROOT}"/tools/nids/*.py "${S}/tools/nids/"
cp -R "${ORBSDK_ROOT}/nids" "${S}/nids"
cp -R "${ORBSDK_ROOT}/examples" "${S}/examples"   # orbis-new makes a project from one
cp "${ORBSDK_ROOT}/scripts/env.sh" "${S}/scripts/"
# env.sh reads the lock files.
cp "${ORBSDK_ROOT}/llvm.lock" "${ORBSDK_ROOT}/freebsd.lock" "${ORBSDK_ROOT}/orbabi.lock" "${ORBSDK_ROOT}/VERSION" "${ORBSDK_ROOT}/LICENSE" "${S}/"
: > "${S}/.orbsdk-installed"

# --- libexec/liborbispkg: PkgTool.Core, built by orbsdk ------------------------------------------
cp -R "$(dirname "${ORBSDK_PKGTOOL}")" "${STAGE}/libexec/liborbispkg"

# --- libexec/llvm: a library that the official LLVM for Linux needs and newer systems do not have. doc-54 -------
if [[ ${ORBSDK_HOSTARCH} == linux-* ]]; then
  mkdir "${STAGE}/libexec/llvm"
  "${ORBSDK_LLVM_BIN}/clang" -O1 -fPIC -shared -nostdlib -fuse-ld=lld -Wl,-soname,libxml2.so.2 -Wl,--build-id=none \
    "-Wl,--version-script=${ORBSDK_ROOT}/toolchain/libxml2.map" "${ORBSDK_ROOT}/toolchain/libxml2.c" -o "${STAGE}/libexec/llvm/libxml2.so.2" \
    || die "libxml2.so.2 was not built"
  asks() { "${ORBSDK_LLVM_BIN}/llvm-nm" -D "$1" "$2" | grep -oE 'xml[A-Za-z]+@+LIBXML2_[0-9.]+' | sed 's/@@*/@/' | LC_ALL=C sort; }
  [[ "$(asks --undefined-only "${ORBSDK_LLVM_BIN}/ld.lld")" == "$(asks --defined-only "${STAGE}/libexec/llvm/libxml2.so.2")" ]] \
    || die "toolchain/libxml2.c has not exactly what ld.lld asks for"
fi

cp "${ORBSDK_ROOT}/toolchain/install.sh" "${ORBSDK_ROOT}/toolchain/LICENSES.md" "${STAGE}/"

# --- the archive: sorted, owned by 0:0, dated by the commit ---------------------------------------
EPOCH="$(git -C "${ORBSDK_ROOT}" log -1 --format=%ct 2>/dev/null || echo 0)"
python3 - "${DIST}" "${NAME}" "${EPOCH}" <<'PY' | zstd -q -19 -T0 -f -o "${DIST}/${NAME}.part" || die "archive failed"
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
mv "${DIST}/${NAME}.part" "${DIST}/${NAME}.tar.zst"
printf 'ok       %s (%s)\n' "${DIST}/${NAME}.tar.zst" "$(du -h "${DIST}/${NAME}.tar.zst" | cut -f1)"

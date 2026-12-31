#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# The first step of build-sdk.sh: an empty sysroot with the headers, the import stubs, the crt and the linker script, and
# the compiler driver in bin/. doc-10.
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
[[ $# -eq 0 ]] || { orbsdk_usage "$0" >&2; exit 2; }

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

T="${ORBSDK_TARGET}"
INC="${ORBSDK_SYSROOT}/usr/include"
LIB="${ORBSDK_SYSROOT}/usr/lib"

[[ -x ${ORBSDK_LLVM_BIN}/llvm-ar ]] || incomplete "no pinned LLVM; run scripts/fetch-llvm.sh"
bash "${ORBSDK_ROOT}/scripts/fetch-freebsd.sh" --check >/dev/null || incomplete "no pinned FreeBSD source; run scripts/fetch-freebsd.sh"
if [[ ${T} == orbis ]]; then
  [[ -d ${ORBSDK_SDK}/include/orbis ]] || incomplete "no OpenOrbis SDK at ${ORBSDK_SDK}; set OO_PS4_TOOLCHAIN"
else
  bash "${ORBSDK_ROOT}/scripts/fetch-orbabi.sh" --check >/dev/null || incomplete "no pinned orbabi; run scripts/fetch-orbabi.sh"
fi

rm -rf "${ORBSDK_SYSROOT:?}"
mkdir -p "${INC}" "${LIB}/ldscripts"

# --- FreeBSD's headers, as include/Makefile installs them, with orbsdk's patches (doc-20) ---
FREEBSD_INC="${ORBSDK_BUILD}/freebsd-include"
rm -rf "${FREEBSD_INC:?}"; mkdir -p "${FREEBSD_INC}"
while read -r dst src; do
  [[ -z ${dst} || ${dst} == \#* ]] && continue
  mkdir -p "${FREEBSD_INC}/$(dirname "${dst}")"
  if [[ ${src} == @* ]]; then   # a link to another header of the list
    up=""; [[ ${dst} != */* ]] || up="$(dirname "${dst}" | sed -E 's|[^/]+|..|g')/"
    ln -s "${up}${src#@}" "${FREEBSD_INC}/${dst}"
  else
    cp "${ORBSDK_FREEBSD}/${src}" "${FREEBSD_INC}/${dst}"
  fi
done < "${ORBSDK_ROOT}/sysroot/freebsd-headers.txt"
cp "${ORBSDK_FREEBSD}/lib/libstdthreads/threads.h" "${FREEBSD_INC}/"
version="$(awk '/^#define[[:space:]]+__FreeBSD_version/{print $3; exit}' "${ORBSDK_FREEBSD}/sys/sys/param.h")"
[[ -n ${version} ]] || die "no __FreeBSD_version in sys/sys/param.h"
printf '#ifndef _OSRELDATE_H_\n#define _OSRELDATE_H_\n#define __FreeBSD_version %s\n#endif\n' "${version}" > "${FREEBSD_INC}/osreldate.h"
for p in "${ORBSDK_ROOT}"/sysroot/patches/freebsd/*.patch; do
  patch -s -p1 -d "${FREEBSD_INC}" --no-backup-if-mismatch < "${p}" || die "$(basename "${p}") does not apply"
done

# --- the declarations of Sony's API: the platform only, because what a program chooses is a portlib (decision-26) ---
SONY_INC="${ORBSDK_BUILD}/sdk-include"
rm -rf "${SONY_INC:?}"; mkdir -p "${SONY_INC}"
if [[ ${T} == orbis ]]; then
  cp -R "${ORBSDK_SDK}/include/stb" "${SONY_INC}/" || die "the OpenOrbis SDK has no include/stb"
  while read -r dst src; do
    [[ -z ${dst} || ${dst} == \#* ]] && continue
    mkdir -p "${SONY_INC}/$(dirname "${dst}")"
    cp "${ORBSDK_SDK}/include/${src:-${dst}}" "${SONY_INC}/${dst}" || die "sysroot/orbis-headers.txt names a header that the SDK does not have"
  done < "${ORBSDK_ROOT}/sysroot/orbis-headers.txt"
else
  mkdir "${SONY_INC}/${T}"
  cp "${ORBSDK_ORBABI}/include/${T}"/*.h "${ORBSDK_ORBABI}/include"/{UNLICENSE,LICENSE-FreeBSD} "${SONY_INC}/${T}/" \
    || die "orbabi has no declarations for ${T}"
fi

# --- the layers, the most important last ---
for layer in "${SONY_INC}" "${FREEBSD_INC}" "${ORBSDK_ROOT}/runtime/liborbis/include" "${ORBSDK_ROOT}/sysroot/headers"; do
  cp -RL "${layer}/." "${INC}/"
done
[[ ${T} == orbis ]] || rm -rf "${INC:?}/orbis"   # corrections of OpenOrbis's headers
printf 'headers  %s files\n' "$(find "${INC}" -type f | wc -l | tr -d ' ')"

# --- import stubs. libc is orbsdk's own and FreeType is a portlib, so Sony's do not get those names (decision-28) ---
NIDS="${ORBSDK_ROOT}/nids"; [[ ${T} == orbis ]] || NIDS+="/${T}"
python3 "${ORBSDK_ROOT}/tools/orbis-nids.py" stubs --db "${NIDS}" --out "${LIB}" --llvm-bin "${ORBSDK_LLVM_BIN}" \
  --exclude libc --exclude libfreetype || die "import stub generation failed"
if [[ ${T} == prospero ]]; then
  # The crt imports Need_sceLibcInternal (doc-31, section 6). A stub with this name alone, because with the whole
  # library on the link line Sony's libc would answer for a function that ours does not have.
  printf '.globl Need_sceLibcInternal\n.type Need_sceLibcInternal,@object\n.data\nNeed_sceLibcInternal: .long 0\n.size Need_sceLibcInternal, 4\n' |
    "${ORBSDK_LLVM_BIN}/clang" --target=x86_64-unknown-freebsd11 -x assembler -c - -o "${ORBSDK_BUILD}/need-libc.o" &&
  "${ORBSDK_LLVM_BIN}/ld.lld" -shared -m elf_x86_64 -soname libSceLibcInternal.so "${ORBSDK_BUILD}/need-libc.o" \
    -o "${LIB}/liborbsdk-need-libc.so" || die "the stub of Need_sceLibcInternal does not link"
fi

# Their functions are in the libc and libkernel; the names are for a program that asks for them.
for l in pthread dl rt; do "${ORBSDK_LLVM_BIN}/llvm-ar" rc "${LIB}/lib${l}.a"; done
bash "${ORBSDK_ROOT}/runtime/crt/build.sh" "${LIB}" || die "the crt did not build"
cp "${ORBSDK_ROOT}/sysroot/ldscripts/${T}.ld" "${LIB}/ldscripts/"

bash "${ORBSDK_ROOT}/scripts/build-driver.sh"

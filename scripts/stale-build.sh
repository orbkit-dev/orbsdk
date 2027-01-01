#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# One function, sourced after scripts/env.sh: throw away a build directory that was configured
# against a different sysroot, or from other sources.
#
#   orbsdk_fresh_build_dir <dir> [<sources>]     removes <dir> if its stamp is not this sysroot's, then stamps it
#
# The sysroot's path stays the same when its content changes, so meson and CMake would keep old objects and old configure
# results. The ABI stamp is a hash of the sysroot's headers and libraries. decision-17.
# CMake refuses a build directory of other sources, and scripts/port-source.sh gives a new directory for every change of
# a patch. A script whose CMake project is in that directory names it.
orbsdk_fresh_build_dir() {
  local dir="${1:?orbsdk_fresh_build_dir needs a directory}" abi stamped
  [[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || {
    printf 'no sysroot ABI stamp at %s; run scripts/build-sdk.sh\n' "${ORBSDK_SYSROOT}" >&2
    return 4
  }
  # Two checkouts can have one work directory and equal sysroots, and the paths in a build directory are one's.
  abi="$(cat "${ORBSDK_SYSROOT}/.orbsdk-abi") ${ORBSDK_SYSROOT}${2:+ $2}"
  if [[ -d ${dir} ]]; then
    stamped="$(cat "${dir}/.orbsdk-abi" 2>/dev/null || true)"
    if [[ ${stamped} != "${abi}" ]]; then
      printf 'sysroot  ABI %s, this build directory was configured against %s; removing %s\n' \
        "${abi}" "${stamped:-an unstamped sysroot}" "${dir}"
      rm -rf "${dir}"
    fi
  fi
  mkdir -p "${dir}"
  printf '%s\n' "${abi}" > "${dir}/.orbsdk-abi"
}

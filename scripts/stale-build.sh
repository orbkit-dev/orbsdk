#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# One function, sourced after scripts/env.sh: throw away a build directory that was configured
# against a different sysroot.
#
#   orbsdk_fresh_build_dir <dir>     removes <dir> if its stamp is not this sysroot's, then stamps it
#
# ⚠ WHY THIS IS NEEDED AT ALL, AND WHY NO BUILD SYSTEM DOES IT FOR YOU. The sysroot's path never
# changes; only what is inside it does. So after the C library or the headers are rebuilt, meson and
# CMake both find every object up to date and every cached configure result still valid — and a cached
# result is the dangerous half. OpenGothic's dmusic caches "this platform has <threads.h>", which musl
# answered yes and FreeBSD answers no; Mesa relinked 1209 objects carrying musl's struct layouts and
# reported success. Both are silent, and both produce an image that links.
#
# The sysroot's ABI stamp (decision-17) is the right thing to compare: it is a hash of every header by
# path and content, so it moves exactly when a compile against those headers could mean something
# different. ORB-58.
orbsdk_fresh_build_dir() {
  local dir="${1:?orbsdk_fresh_build_dir needs a directory}" abi stamped
  [[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || {
    printf 'no sysroot ABI stamp at %s; run scripts/build-sysroot.sh\n' "${ORBSDK_SYSROOT}" >&2
    return 4
  }
  # Two checkouts can have one work directory and equal sysroots, and the paths in a build directory are one's.
  abi="$(cat "${ORBSDK_SYSROOT}/.orbsdk-abi") ${ORBSDK_SYSROOT}"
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

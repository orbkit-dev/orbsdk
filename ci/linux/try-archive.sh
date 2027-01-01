#!/usr/bin/env bash
# Copyright (c) 2027 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Install the SDK's archive for Linux on clean systems, two Ubuntu and a Fedora, that have only the packages a user is told to
# install, and build what orbis-new makes, for both consoles. It needs docker.
#
#   ci/linux/try-archive.sh <archive> [<directory with an unpacked LLVM, as in ~/.orbis>] [<directory for the results>]
#
# Without the LLVM install.sh downloads it, 2 GB for each system. The results are the eboot.bin of examples/hello for both
# consoles, built in /private/tmp/orbsdk-same with a fixed date, to compare with those of another host.
# Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -euo pipefail
[[ $# -ge 1 && $# -le 3 && -f $1 ]] || { sed -n '8p' "$0" >&2; exit 2; }
command -v docker >/dev/null || { printf 'INCOMPLETE  no docker\n' >&2; exit 4; }
ARCHIVE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; MOUNTS=(-v "${ARCHIVE}:/sdk.tar.zst:ro")
case "${ARCHIVE}" in *-linux-x64.tar.zst) PLATFORM=linux/amd64 ;; *-linux-arm64.tar.zst) PLATFORM=linux/arm64 ;; *) sed -n '8p' "$0" >&2; exit 2 ;; esac
[[ -z ${2:-} ]] || MOUNTS+=(-v "$2:/cache:ro" -e ORBIS_CACHE=/cache)
[[ -z ${3:-} ]] || { mkdir -p "$3"; MOUNTS+=(-v "$(cd "$3" && pwd):/results"); }

try() { # try <image> <command that installs the packages>
  docker run --rm --platform "${PLATFORM}" "${MOUNTS[@]}" -e INSTALL="$2" "$1" bash -c '
    set -euo pipefail
    eval "${INSTALL}" > /tmp/packages.log 2>&1 || { tail -5 /tmp/packages.log; exit 1; }
    useradd -m user; chmod 777 /results 2>/dev/null || true
    exec su user -c "ORBIS_CACHE=${ORBIS_CACHE:-} bash -euo pipefail -c \"\$0\"" -- "$0"
  ' '
    cd; tar -xf /sdk.tar.zst; R="$(echo "$PWD"/orbsdk-*)"; . /etc/os-release
    [[ -n ${ORBIS_CACHE} ]] || unset ORBIS_CACHE
    "$R/install.sh" > install.log 2>&1 || { tail -5 install.log; exit 1; }
    for t in c cpp vulkan sdl2; do
      { "$R/bin/orbis-new" "new-$t" --type $t && "new-$t/build.sh" ps4 && "new-$t/build.sh" ps5; } > $t.log 2>&1 \
        || { printf "FAILED  %s on %s\n" $t "${PRETTY_NAME}"; tail -15 $t.log; exit 1; }
      ls new-$t/build/ps4/TMPS*.pkg new-$t/build/ps5/TMPS*/eboot.bin > /dev/null
    done
    if [[ -d /results ]]; then
      W=/private/tmp/orbsdk-same; cp -R "$R/share/orbsdk/examples/hello" $W/src
      for c in bin/orbis prospero/bin/prospero; do
        { "$R/$c-cmake" -G Ninja -S $W/src -B $W/b -DCMAKE_BUILD_TYPE=Release "-DPS4_APP_BUILD_DATE_STICKY=2000-01-01 00:00" && cmake --build $W/b; } > hello.log 2>&1 || { tail -15 hello.log; exit 1; }
        cp $W/b/eboot.bin "/results/${ID}${VERSION_ID}-${c##*/}.bin"; rm -rf $W/b
      done
    fi
    printf "ok       %s %s: installs, and c, cpp, vulkan and sdl2 projects build for both consoles\n" "${PRETTY_NAME}" "$(uname -m)"
  '
}
SAME='mkdir -p /private/tmp/orbsdk-same && chmod 777 /private/tmp/orbsdk-same'
UBUNTU="${SAME} && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates cmake ninja-build python3 lftp glslang-tools zstd curl xz-utils netcat-openbsd"
# util-linux is for this script: su.
FEDORA="${SAME} && dnf install -y util-linux cmake ninja-build python3 lftp glslang zstd curl xz tar nmap-ncat"
failed=0
# One after the other: each has its own copy of LLVM, 8 GB.
for i in ubuntu:24.04 ubuntu:26.04; do try "${i}" "${UBUNTU}" || failed=1; done
try fedora:latest "${FEDORA}" || failed=1
exit "${failed}"

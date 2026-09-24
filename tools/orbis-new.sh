#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Start a PlayStation 4 project on orbsdk, or report what is missing. See doc-12.
#
#   tools/orbis-new.sh --check                 report what is missing, change nothing
#   tools/orbis-new.sh mygame                  a C project in ./mygame
#   tools/orbis-new.sh mygame --type cpp       C++ instead
#   tools/orbis-new.sh mygame --type vulkan    C with RADV, a swapchain and a triangle
#   tools/orbis-new.sh mygame --dir ~/src      somewhere other than the current directory
#
# Exit codes: 0 ok · 1 something is missing or the project exists · 2 usage
set -euo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

NAME=""; TYPE="c"; DEST="$PWD"; CHECK_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK_ONLY=1; shift ;;
    --type)  TYPE="${2:-}"; shift 2 ;;
    --dir)   DEST="${2:-}"; shift 2 ;;
    -h|--help) sed -n '5,13p' "$0"; exit 2 ;;
    -*)      echo "unknown option: $1" >&2; exit 2 ;;
    *)       NAME="$1"; shift ;;
  esac
done
case "$TYPE" in c|cpp|vulkan) ;; *) echo "--type must be c, cpp or vulkan" >&2; exit 2 ;; esac

ok()   { printf '  ok       %s\n' "$*"; }
TODO=()
miss() { printf '  missing  %s\n' "$1"; TODO+=("$2"); }
have() { command -v "$1" >/dev/null 2>&1; }

echo "host tools"
for t in cmake ninja python3 lftp; do
  if have "$t"; then ok "$t"; else miss "$t" "install $t"; fi
done
if [[ $TYPE == vulkan ]]; then
  if have glslangValidator; then ok glslangValidator; else miss "glslangValidator, which compiles the shaders at build time" "install glslang"; fi
fi
if [[ $(uname -s) == Darwin ]]; then
  if /usr/bin/pgrep -q oahd 2>/dev/null || [[ -d /Library/Apple/usr/share/rosetta ]]; then
    ok "Rosetta 2, for the SDK's x86_64 packaging tools"
  else
    miss "Rosetta 2: PkgTool.Core is x86_64" "softwareupdate --install-rosetta --agree-to-license"
  fi
fi

echo "orbsdk"
if [[ -x ${ORBSDK_LLVM_BIN}/clang ]]; then ok "LLVM ${ORBSDK_LLVM_VERSION}"; else miss "the pinned LLVM ${ORBSDK_LLVM_VERSION}" "${ORBSDK_ROOT}/scripts/fetch-llvm.sh"; fi
# One thing is still read from the SDK, so the probe names it rather than lib/libc.a, which this SDK has
# not used since ORB-18: include/orbis, header layer 4, which ORB-79.2 removes. PkgTool.Core stopped
# coming from it in ORB-79.3.2 and is its own line below.
if [[ -d ${ORBSDK_SDK}/include/orbis ]]; then ok "OpenOrbis SDK at ${ORBSDK_SDK} (include/orbis)"; else miss "the OpenOrbis SDK at ${ORBSDK_SDK}" "unpack OpenOrbis v0.5.4 (toolchain-llvm-18.tar.gz) into ${ORBSDK_SDK}, or set OO_PS4_TOOLCHAIN"; fi
if [[ -x ${ORBSDK_PKGTOOL} ]]; then ok "PkgTool.Core at ${ORBSDK_PKGTOOL}"; else miss "PkgTool.Core, built from orbsdk's LibOrbisPkg fork" "${ORBSDK_ROOT}/scripts/build-pkgtool.sh"; fi
if [[ -s ${ORBSDK_PREFIX}/lib/liborbis.a ]]; then ok "runtimes in ${ORBSDK_PREFIX}"; else miss "orbsdk's runtimes" "${ORBSDK_ROOT}/scripts/build-runtimes.sh"; fi
if [[ -f ${ORBSDK_SYSROOT}/.orbsdk-sysroot ]]; then ok "sysroot at ${ORBSDK_SYSROOT}"; else miss "the sysroot" "${ORBSDK_ROOT}/scripts/build-sysroot.sh"; fi
if [[ $TYPE == vulkan ]]; then
  if "${ORBSDK_ROOT}/tools/orbis-portlib.sh" check orbis-mesa >/dev/null 2>&1; then ok "Mesa in ${ORBSDK_PORTLIBS}"; else miss "the Mesa portlib, built on this sysroot" "${ORBSDK_ROOT}/tools/orbis-portlib.sh build orbis-mesa"; fi
fi

echo
if (( ${#TODO[@]} )); then
  echo "${#TODO[@]} step(s) to do; nothing was created:"
  i=1; for t in "${TODO[@]}"; do printf '  %d. %s\n' "$i" "$t"; i=$((i+1)); done
  exit 1
fi
echo "everything needed is present."
(( CHECK_ONLY )) && exit 0
[[ -n $NAME ]] || { echo "give it a project name: $0 <name> [--type c|cpp|vulkan]"; exit 2; }

PROJ="$DEST/$NAME"
[[ -e $PROJ ]] && { echo "$PROJ already exists; refusing to write into it" >&2; exit 1; }
mkdir -p "$PROJ"
# A random title id; two packages with the same one replace each other on the console.
TITLEID="TMPS$(printf '%05d' $(( (RANDOM % 89999) + 10000 )))"
SRC="main.c"; LANGS="C"; [[ $TYPE == cpp ]] && { SRC="main.cpp"; LANGS="CXX"; }

{
  echo "cmake_minimum_required(VERSION 3.16)"
  echo "project($NAME $LANGS)"
  echo 'if(NOT PS4 OR NOT ORBSDK_ROOT)'
  echo '  message(FATAL_ERROR "configure with -DCMAKE_TOOLCHAIN_FILE=<orbsdk>/cmake/orbsdk.cmake")'
  echo 'endif()'
  echo
  echo "add_executable($NAME $SRC)"
  if [[ $TYPE == vulkan ]]; then
    cat <<'CMAKE'
find_program(GLSLANG NAMES glslangValidator glslang REQUIRED)
function(orbis_spv stem)
  add_custom_command(
    OUTPUT  "${CMAKE_CURRENT_BINARY_DIR}/tri_${stem}_spv.h"
    COMMAND "${GLSLANG}" -V "${CMAKE_CURRENT_LIST_DIR}/tri.${stem}"
            --vn "tri_${stem}_spv" -o "${CMAKE_CURRENT_BINARY_DIR}/tri_${stem}_spv.h"
    DEPENDS "${CMAKE_CURRENT_LIST_DIR}/tri.${stem}")
endfunction()
orbis_spv(vert)
orbis_spv(frag)
CMAKE
    echo "target_sources($NAME PRIVATE \"\${CMAKE_CURRENT_BINARY_DIR}/tri_vert_spv.h\" \"\${CMAKE_CURRENT_BINARY_DIR}/tri_frag_spv.h\")"
    echo "target_include_directories($NAME PRIVATE \"\${CMAKE_CURRENT_BINARY_DIR}\")"
    echo 'add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)'
    echo "target_link_libraries($NAME PRIVATE ps4-vkloader)"
  fi
  echo
  echo "orbsdk_verify()"
  echo "orbis_create_eboot($NAME)"
  echo "orbis_create_pkg($NAME TITLE_ID $TITLEID TITLE \"$NAME\")"
} > "$PROJ/CMakeLists.txt"

if [[ $TYPE == vulkan ]]; then
  cp "${ORBSDK_ROOT}/examples/triangle/tri.vert" "${ORBSDK_ROOT}/examples/triangle/tri.frag" "$PROJ/"
  cp "${ORBSDK_ROOT}/examples/triangle/triangle.c" "$PROJ/main.c"
else
  cat > "$PROJ/$SRC" <<SRCF
/* $NAME: a PlayStation 4 program on orbsdk. */
#include <stdio.h>
#include <unistd.h>

int main(void)
{
    /* stdout goes to klog; tools/logs.sh klog shows it. */
    printf("$NAME: alive\\n");
    fflush(stdout);

    /* your program here */

    /* Returning from main ends in a SIGSYS crash report, which is this console's normal exit
     * (doc-4). Idle instead if the report is in the way, and close the title from the PS menu. */
    for (;;)
        sleep(1);
}
SRCF
fi

cat > "$PROJ/build.sh" <<BUILDSH
#!/usr/bin/env bash
# Build and package $NAME; --deploy puts the package on the console.
set -euo pipefail
HERE="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
ORBSDK_ROOT="\${ORBSDK_ROOT:-${ORBSDK_ROOT}}"
cmake -G Ninja -S "\$HERE" -B "\$HERE/build" -DCMAKE_TOOLCHAIN_FILE="\$ORBSDK_ROOT/cmake/orbsdk.cmake" -DCMAKE_BUILD_TYPE=Release
cmake --build "\$HERE/build"
pkg="\$HERE/build/IV0000-${TITLEID}_00-${TITLEID}0000000.pkg"
echo "package: \$pkg"
if [[ "\${1:-}" == --deploy ]]; then
  "\$ORBSDK_ROOT/tools/deploy.sh" --pkg "\$pkg" --name "$NAME-${TITLEID}-\$(date +%H%M)"
fi
BUILDSH
chmod +x "$PROJ/build.sh"
printf 'build/\n' > "$PROJ/.gitignore"

echo "created $PROJ (title id $TITLEID)"
echo "  cd $PROJ && ./build.sh --deploy"

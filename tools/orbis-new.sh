#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Start a project for the PlayStation 4 and the PlayStation 5, or report what is missing. See doc-12.
#
#   orbis-new --check                 report what is missing, change nothing
#   orbis-new mygame                  a C project in ./mygame
#   orbis-new mygame --type cpp       C++ instead
#   orbis-new mygame --type vulkan    C with a Vulkan triangle
#   orbis-new mygame --type sdl2      C with SDL2: picture, sound and controller
#   orbis-new mygame --dir ~/src      somewhere other than the current directory
#
# Exit codes: 0 ok · 1 something is missing or the project exists · 2 usage
set -euo pipefail
export ORBSDK_TARGET=orbis   # the directory of the PlayStation 5 is inside this one's
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

NAME=""; TYPE="c"; DEST="$PWD"; CHECK_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK_ONLY=1; shift ;;
    --type)  TYPE="${2:-}"; shift 2 || { echo "--type needs a word" >&2; exit 2; } ;;
    --dir)   DEST="${2:-}"; shift 2 || { echo "--dir needs a directory" >&2; exit 2; } ;;
    -h|--help) orbsdk_usage "$0"; exit 0 ;;
    -*)      echo "unknown option: $1" >&2; exit 2 ;;
    *)       NAME="$1"; shift ;;
  esac
done
[[ -z $NAME || $NAME =~ ^[A-Za-z][A-Za-z0-9_-]*$ ]] || { echo "a project name is letters, digits, - and _, and starts with a letter" >&2; exit 2; }
case "$TYPE" in c|cpp|vulkan|sdl2) ;; *) echo "--type must be c, cpp, vulkan or sdl2" >&2; exit 2 ;; esac
case "$NAME" in test|install|all|clean|help|package|edit_cache|rebuild_cache) echo "CMake keeps the name $NAME for itself" >&2; exit 2 ;; esac

ok()   { printf '  ok       %s\n' "$*"; }
TODO=()
miss() { printf '  missing  %s\n' "$1"; TODO+=("$2"); }
have() { command -v "$1" >/dev/null 2>&1; }

echo "host tools"
for t in cmake ninja python3; do
  if have "$t"; then ok "$t"; else miss "$t" "install $t"; fi
done
# A build needs no lftp, so a server can do without it.
if have lftp; then ok lftp; else printf '  note     no lftp; install it to copy packages to a console\n'; fi
if [[ $TYPE == vulkan ]]; then
  if have glslangValidator || have glslang; then ok glslang; else miss "glslang, which compiles the shaders at build time" "install glslang"; fi
fi

echo "orbsdk"
if (( ORBSDK_INSTALLED )); then
  if [[ -x ${ORBSDK_LLVM_BIN}/clang ]]; then ok "LLVM ${ORBSDK_LLVM_VERSION}"; else miss "LLVM ${ORBSDK_LLVM_VERSION}" "${ORBSDK_BUILD}/install.sh"; fi
else
  if [[ -x ${ORBSDK_LLVM_BIN}/clang ]]; then ok "LLVM ${ORBSDK_LLVM_VERSION}"; else miss "LLVM ${ORBSDK_LLVM_VERSION}" "${ORBSDK_ROOT}/scripts/fetch-llvm.sh"; fi
  if [[ -x ${ORBSDK_PKGTOOL} ]]; then ok "PkgTool.Core"; else miss "PkgTool.Core, which packs for the PlayStation 4" "${ORBSDK_ROOT}/scripts/build-pkgtool.sh"; fi
  for t in orbis prospero; do
    b="${ORBSDK_BUILD}"; [[ $t == orbis ]] || b+="/$t"
    if [[ -f $b/sysroot/.orbsdk-sysroot ]]; then ok "sysroot for $t"; else miss "the sysroot for $t" "ORBSDK_TARGET=$t ${ORBSDK_ROOT}/scripts/build-sdk.sh"; fi
    lib=""
    case "$TYPE" in vulkan) lib=orbis-mesa; file=libvulkan_radeon.a ;; sdl2) lib=sdl2; file=libSDL2.a ;; esac
    [[ -z $lib ]] || if [[ -s $b/portlibs/lib/$file ]]; then ok "$lib for $t"; else miss "$lib for $t" "ORBSDK_TARGET=$t ${ORBSDK_ROOT}/tools/orbis-portlib.sh build $lib"; fi
  done
fi

echo
if (( ${#TODO[@]} )); then
  echo "${#TODO[@]} step(s) to do; nothing was created:"
  i=1; for t in "${TODO[@]}"; do printf '  %d. %s\n' "$i" "$t"; i=$((i+1)); done
  exit 1
fi
echo "everything needed is present."
(( CHECK_ONLY )) && exit 0
[[ -n $NAME ]] || { echo "give it a project name: orbis-new <name> [--type c|cpp|vulkan|sdl2]"; exit 2; }

PROJ="$DEST/$NAME"
[[ -e $PROJ ]] && { echo "$PROJ already exists; refusing to write into it" >&2; exit 1; }
mkdir -p "$PROJ"
# A random title id; two programs with the same one replace each other on the console.
TITLEID="TMPS$(printf '%05d' $(( (RANDOM * 32768 + RANDOM) % 90000 + 10000 )))"

# The project is an example with another name.
case "$TYPE" in c|cpp) EXAMPLE=hello ;; vulkan) EXAMPLE=triangle ;; sdl2) EXAMPLE=sdl2 ;; esac
python3 - "${ORBSDK_ROOT}/examples/$EXAMPLE" "$PROJ" "$NAME" "$TITLEID" "$TYPE" <<'PY'
import os, re, shutil, sys
source, project, name, title_id, kind = sys.argv[1:]
example = os.path.basename(source)
main = "main.cpp" if kind == "cpp" else "main.c"
for f in os.listdir(source):
    if f == "CMakeLists.txt":
        text = open(os.path.join(source, f), encoding="utf-8").read()
        text = text[text.index("cmake_minimum_required"):]
        text = re.sub(r"\b%s\.c\b" % example, main, text)
        text = re.sub(r"\borbsdk_%s C\b" % example, "%s %s" % (name, "CXX" if kind == "cpp" else "C"), text)
        text = re.sub(r'TITLE_ID \w+ TITLE "[^"]*"', 'TITLE_ID %s TITLE "%s"' % (title_id, name), text)
        text = re.sub(r"\b%s\b" % example, name, text)
        open(os.path.join(project, f), "w", encoding="utf-8").write(text)
    elif f.endswith(".c"):
        shutil.copyfile(os.path.join(source, f), os.path.join(project, main))
    else:
        shutil.copyfile(os.path.join(source, f), os.path.join(project, f))
PY
if [[ $EXAMPLE == hello ]]; then
  cat > "$PROJ"/main.* <<SRC
/* What a program prints goes to the console's log. */
#include <stdio.h>

int main(void)
{
    printf("$NAME: hello\\n");
    return 0;
}
SRC
fi

cat > "$PROJ/build.sh" <<'BUILD'
#!/usr/bin/env bash
# Build this program for a console; --deploy copies it there. ORBIS_CONSOLE is the console's address.
#
#   ./build.sh ps4|ps5 [--deploy]
#
# The SDK is the directory that ORBSDK names, or the one in the file .orbsdk, which belongs to this computer only, or the one on PATH.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
if [[ -z ${ORBSDK:-} ]]; then
  [[ ! -f .orbsdk ]] || ORBSDK="$(cat .orbsdk)"
  if [[ ! -x ${ORBSDK:-}/bin/orbis-cmake ]] && c="$(command -v orbis-cmake)"; then ORBSDK="$(cd "$(dirname "$c")/.." && pwd)"; fi
fi
[[ -x ${ORBSDK:-}/bin/orbis-cmake ]] || { echo "no orbsdk: put its bin directory on PATH, or set ORBSDK to its directory" >&2; exit 1; }
case "${1:-}" in
  ps4) cmake="$ORBSDK/bin/orbis-cmake" ;;
  ps5) cmake="$ORBSDK/prospero/bin/prospero-cmake" ;;
  *) echo "usage: ./build.sh ps4|ps5 [--deploy]" >&2; exit 2 ;;
esac
case "${2:-}" in ''|--deploy) ;; *) echo "usage: ./build.sh ps4|ps5 [--deploy]" >&2; exit 2 ;; esac
"$cmake" -G Ninja -S . -B "build/$1" -DCMAKE_BUILD_TYPE=Release
cmake --build "build/$1"
[[ ${2:-} != --deploy ]] || cmake --build "build/$1" --target deploy
BUILD
chmod +x "$PROJ/build.sh"
printf '%s\n' "${ORBSDK_BUILD}" > "$PROJ/.orbsdk"
printf 'build/\n.orbsdk\n' > "$PROJ/.gitignore"

echo "created $PROJ (title id $TITLEID)"
echo "  cd $PROJ && ./build.sh ps4        # or ps5; --deploy copies it to the console at ORBIS_CONSOLE"

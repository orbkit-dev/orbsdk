#!/usr/bin/env bash
# Build Mesa (RADV + zink + EGL/GLES) against orbsdk's headers and C++ runtime. ORB-1 4b.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# ⚠ SEPARATE BUILD DIRECTORY, deliberately outside the Mesa tree. mesa-ps4/build-orbis is what the
# known-good OpenGothic links against, and it is not touched. This builds into
# ~/.cache/orbsdk-mesa-<abi>/build and marks the result with .orbsdk-<abi>, which is how
# tests/opengothic/build.sh tells a narrow Mesa from a wide one before it will link a narrow port.
#
# The configure line is mesa-ps4's own (build-support/orbis/build.sh), and the cross file is
# generated from the kit's template the same way. What differs, and nothing else:
#   c_args, cpp_args    orbsdk's headers ahead of the overlay; for cpp, -nostdinc++ with orbsdk's
#                       libc++ headers instead of the SDK's libc++ 11
#   *_link_args         orbsdk's libc++, libc++abi and libunwind instead of -lc++
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
PORTS="$(cd "${ROOT}/.." && pwd)"

ABI="${ORBSDK_ABI:-narrow}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --abi) shift; ABI="${1:?}" ;;
    -h|--help) printf 'usage: build.sh [--abi narrow|wide]\n' >&2; exit 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
[[ ${ABI} == narrow || ${ABI} == wide ]] || { printf 'bad --abi: %s\n' "${ABI}" >&2; exit 2; }

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

TREE="${ORBIS_MESA_SRC:-${PORTS}/mesa-ps4}"
KIT="${ORBIS_KIT_DIR:-${PORTS}/orbis-porting-kit}"
COMPAT="${ORBIS_COMPAT_DIR:-${PORTS}/orbis-compat}"
SDK="${OO_PS4_TOOLCHAIN:-${HOME}/.local/opt/openorbis}"
PREFIX="${ROOT}/build/prefix-${ABI}"
WORK="${HOME}/.cache/orbsdk-mesa-${ABI}"
BUILD="${WORK}/build"
CROSS="${WORK}/cross"

VERSION="$(awk -F': *' '/^version:/{print $2; exit}' "${ROOT}/llvm.lock")"
case "$(uname -s)/$(uname -m)" in
  Darwin/arm64) HOSTARCH=macos-arm64 ;; Linux/x86_64) HOSTARCH=linux-x64 ;;
  Linux/aarch64|Linux/arm64) HOSTARCH=linux-arm64 ;; *) incomplete "unsupported host" ;;
esac
BIN="${HOME}/.orbis/llvm/${VERSION}/${HOSTARCH}/bin"

[[ -f ${TREE}/meson.build ]]                 || incomplete "no Mesa tree at ${TREE}"
[[ -f ${KIT}/cmake/orbis.ini.in ]]           || incomplete "no cross-file template in ${KIT}"
[[ -f ${COMPAT}/build/liborbis-compat.a ]]   || incomplete "no built overlay at ${COMPAT}"
[[ -s ${PREFIX}/lib/libc++.a ]]              || incomplete "no ${ABI} runtimes; run scripts/build-runtimes.sh --abi ${ABI}"
[[ -x ${BIN}/clang ]]                        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
command -v nix >/dev/null                    || incomplete "nix is not on PATH; Mesa's host build tools come from nixpkgs#mesa"
[[ -d ${TREE}/subprojects/zlib-1.3.1 ]]      || incomplete "zlib subproject missing; run mesa-ps4's own build once"

mkdir -p "${CROSS}/lib/pkgconfig"

# --- the cross file ------------------------------------------------------------
# Same substitution as mesa-ps4 build-support/orbis/build.sh:107-111, but pointing the compilers at
# the pinned LLVM rather than whatever clang is first on PATH.
sed -e "s|@OO_PS4_TOOLCHAIN@|${SDK}|g" -e "s|@ORBIS_CROSS@|${CROSS}|g" \
    -e "s|@ORBIS_COMPAT@|${COMPAT}|g" -e "s|@ORBIS_KIT@|${KIT}|g" \
    -e "s|@ORBIS_CC@|${BIN}/clang|g"  -e "s|@ORBIS_CXX@|${BIN}/clang++|g" \
    -e "s|@ORBIS_AR@|${BIN}/llvm-ar|g" -e "s|@ORBIS_STRIP@|${BIN}/llvm-strip|g" \
    "${KIT}/cmake/orbis.ini.in" > "${CROSS}/orbis.ini.base"

python3 - "${CROSS}/orbis.ini.base" "${CROSS}/orbis.ini" "${ABI}" "${ROOT}" "${PREFIX}" "${SDK}" "${COMPAT}" <<'PY'
import re, sys
src, dst, abi, root, prefix, sdk, compat = sys.argv[1:]
t = open(src).read()

ours = []
if abi == "narrow":
    ours += ["-isystem", f"{root}/sysroot/headers-narrow"]
ours += ["-isystem", f"{root}/sysroot/headers"]
q = lambda xs: ",".join(f"'{x}'" for x in xs)

# decision-15: the kit's template names the predecessor's triple in all four argument lines.
if "--target=x86_64-pc-freebsd12-elf" not in t:
    sys.exit("the cross-file template no longer names x86_64-pc-freebsd12-elf; update this rewrite")
t = t.replace("--target=x86_64-pc-freebsd12-elf", "--target=x86_64-unknown-freebsd11")

# ORB-4: orbsdk's linker script instead of the kit's.
if "orbis-tls.ld'" not in t:
    sys.exit("the cross-file template no longer names orbis-tls.ld; update this rewrite")
import re as _re
# ORB-5: the overlay's MIT crt1.o instead of the SDK's.
if f"'{sdk}/lib/crt1.o'" not in t:
    sys.exit("the cross-file template no longer names the SDK's crt1.o; update this rewrite")
t = t.replace(f"'{sdk}/lib/crt1.o'", f"'{compat}/build/crt/crt1.o'")
t = _re.sub(r"'-Wl,--script=[^']*orbis-tls\.ld'", f"'-Wl,--script={root}/sysroot/ldscripts/orbis.ld','-Wl,-z,max-page-size=0x4000'", t)

anchor = f"'-isystem','{compat}/include'"
def edit(line, cpp):
    if anchor not in line:
        sys.exit(f"cross file line has no {anchor} to anchor on:\n  {line}")
    line = line.replace(anchor, q(ours) + "," + anchor)
    if cpp:
        sdk_cxx = f"'-isystem','{sdk}/include/c++/v1'"
        if sdk_cxx not in line:
            sys.exit(f"cpp_args has no {sdk_cxx}:\n  {line}")
        # drop the SDK's libc++ 11 headers, and put ours first with -nostdinc++
        line = line.replace("," + sdk_cxx, "")
        line = line.replace("cpp_args = [", "cpp_args = [" + q(["-nostdinc++", "-isystem", f"{prefix}/include/c++/v1"]) + ",", 1)
    return line

out = []
for line in t.splitlines():
    if line.startswith("c_args"):
        line = edit(line, cpp=False)
    elif line.startswith("cpp_args"):
        line = edit(line, cpp=True)
    elif line.startswith(("c_link_args", "cpp_link_args")):
        if "'-lc++'" not in line:
            sys.exit(f"link args have no '-lc++':\n  {line}")
        rt = q([f"{prefix}/lib/libc++.a", f"{prefix}/lib/libc++abi.a", f"{prefix}/lib/libunwind.a"])
        line = line.replace(",'-lc++'", "").replace(",'-lc',", "," + rt + ",'-lc',", 1)
    out.append(line)
open(dst, "w").write("\n".join(out) + "\n")
PY
[[ -s ${CROSS}/orbis.ini ]] || die "cross file not produced"
grep -q "prefix-${ABI}/include/c++/v1" "${CROSS}/orbis.ini" || die "cross file does not name orbsdk's libc++ headers"
! grep -q "openorbis/include/c++/v1" "${CROSS}/orbis.ini"   || die "cross file still names the SDK's libc++ 11 headers"
! grep -q -- "--target=x86_64-pc-freebsd12" "${CROSS}/orbis.ini" || die "cross file still targets the predecessor's triple"
! grep -q "orbis-tls.ld" "${CROSS}/orbis.ini" || die "cross file still names the kit's orbis-tls.ld (ORB-4)"
! grep -q "openorbis/lib/crt1.o" "${CROSS}/orbis.ini" || die "cross file still names the SDK's crt1.o (ORB-5)"

printf 'abi      %s\n' "${ABI}"
printf 'tree     %s (%s)\n' "${TREE}" "$(git -C "${TREE}" rev-parse --short HEAD)"
printf 'build    %s\n' "${BUILD}"

# --- configure: mesa-ps4's own options ------------------------------------------------
BUILD_ID="$(printf 'orbsdk-%s-%s' "$(git -C "${TREE}" rev-parse HEAD)" "${ABI}" | shasum -a 256 | cut -c1-40)"
SETUP=(); [[ -f ${BUILD}/build.ninja ]] && SETUP=(--reconfigure)

( cd "${TREE}" && nix develop nixpkgs#mesa --command env PKG_CONFIG_PATH= \
    PKG_CONFIG_LIBDIR="${CROSS}/lib/pkgconfig" \
  meson setup "${BUILD}" "${SETUP[@]}" --cross-file "${CROSS}/orbis.ini" \
    -Ddefault_library=static -Dwrap_mode=nodownload \
    -Dzstd=disabled -Dvalgrind=disabled -Dlmsensors=disabled -Dlibunwind=disabled \
    -Dvulkan-drivers=amd -Dgallium-drivers=zink \
    -Dopengl=true -Dgles1=enabled -Dgles2=enabled \
    -Degl=enabled -Dglx=disabled -Dgbm=disabled -Dglvnd=disabled \
    -Dvideo-codecs= -Dllvm=disabled -Dxmlconfig=disabled -Dbuildtype=release \
    -Dplatforms=orbis -Dzlib=enabled -Dshader-cache=enabled -Dforce_fallback_for=zlib \
    "-Dradv-build-id=${BUILD_ID}" ) || die "meson setup failed"

grep -q 'Checking for function "sysconf" : YES' "${BUILD}/meson-logs/meson-log.txt" \
  || die "configure did not find sysconf; util/os_misc.c would fail with #error Unsupported *BSD"

# --- build -------------------------------------------------------------------------
# ⚠ Not `ninja -k 0 || true`, which is what the predecessor build does and why its exit status is
# meaningless. A failed target fails this script.
( cd "${TREE}" && nix develop nixpkgs#mesa --command ninja -C "${BUILD}" ) || die "build failed"

for a in src/amd/vulkan/libvulkan_radeon.a; do
  [[ -s ${BUILD}/${a} ]] || die "${a} was not produced"
done

# ⚠ Prove the ABI of what was built, not of what was asked for: compile a probe with the exact
# c_args meson used for the driver and check sizeof(mode_t).
want=2; [[ ${ABI} == wide ]] && want=4
cargs="$(python3 -c "import ast,sys,re; t=open(sys.argv[1]).read(); m=re.search(r'^c_args\s*=\s*(\[.*\])', t, re.M); print(' '.join(ast.literal_eval(m.group(1))))" "${CROSS}/orbis.ini")"
printf '#include <sys/types.h>\n_Static_assert(sizeof(mode_t) == %d, "wrong ABI");\n_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15s");\n' "${want}" > "${WORK}/abi-probe.c"
# shellcheck disable=SC2086
"${BIN}/clang" ${cargs} -fsyntax-only "${WORK}/abi-probe.c" || die "Mesa's c_args are not the ${ABI} ABI"

printf '%s\n' "${ABI}" > "${BUILD}/.orbsdk-${ABI}"
printf 'ok       %s ABI, %s\n' "${ABI}" "$(du -h "${BUILD}/src/amd/vulkan/libvulkan_radeon.a" | cut -f1) libvulkan_radeon.a"

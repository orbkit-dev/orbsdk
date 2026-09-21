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
# The configure line is mesa-ps4's own (build-support/orbis/build.sh). The cross file is generated
# from the assembled sysroot (ORB-38): --sysroot for headers and libraries, and the same compile and
# link line as cmake/orbsdk.cmake.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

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

PREFIX="$(orbsdk_prefix "${ABI}")"
BUILD="$(orbsdk_mesa_build "${ABI}")"
WORK="$(dirname "${BUILD}")"
CROSS="${WORK}/cross"


[[ -f ${ORBSDK_MESA_SRC}/meson.build ]]                 || incomplete "no Mesa tree at ${ORBSDK_MESA_SRC}"
[[ -f ${ORBSDK_COMPAT}/build/liborbis-compat.a ]]   || incomplete "no built overlay at ${ORBSDK_COMPAT}"
[[ -s ${PREFIX}/lib/libc++.a ]]              || incomplete "no ${ABI} runtimes; run scripts/build-runtimes.sh --abi ${ABI}"
[[ -x ${ORBSDK_LLVM_BIN}/clang ]]                        || incomplete "no pinned clang; run scripts/fetch-llvm.sh"
command -v nix >/dev/null                    || incomplete "nix is not on PATH; Mesa's host build tools come from nixpkgs#mesa"
[[ -d ${ORBSDK_MESA_SRC}/subprojects/zlib-1.3.1 ]]      || incomplete "zlib subproject missing; run mesa-ps4's own build once"

mkdir -p "${CROSS}/lib/pkgconfig"

# --- the cross file ------------------------------------------------------------
# Generated here from the sysroot (ORB-38), not from the kit's template: --sysroot and nothing else
# for headers and libraries, the same compile and link line as cmake/orbsdk.cmake.
SR="$(orbsdk_sysroot "${ABI}")"
[[ -f ${SR}/.orbsdk-${ABI} ]] || incomplete "no ${ABI} sysroot; run scripts/build-sysroot.sh --abi ${ABI}"
python3 - "${CROSS}/orbis.ini" "${SR}" "${ORBSDK_LLVM_BIN}" "${CROSS}" <<'PY'
import glob, sys
dst, sr, bin_, cross = sys.argv[1:]
lib = f"{sr}/usr/lib"
whole = open(f"{lib}/cmake/orbsdk/orbsdk-config.cmake").read().split('ORBSDK_SYSROOT_WHOLE_ARCHIVE "')[1].split('"')[0].split()
q = lambda xs: "[" + ",".join(f"'{x}'" for x in xs) + "]"
common = ["--target=x86_64-unknown-freebsd11", f"--sysroot={sr}", "-fPIC", "-funwind-tables",
          "-D__PS4__", "-DPS4", "-D__ORBIS__", "-D_BSD_SOURCE=1"]
link = (["--target=x86_64-unknown-freebsd11", f"--sysroot={sr}", "-nostdlib", "-fuse-ld=lld", "-pie",
         "-Wl,-m,elf_x86_64", f"-Wl,--script={lib}/ldscripts/orbis.ld", "-Wl,-z,max-page-size=0x4000",
         "-Wl,--eh-frame-hdr", "-Wl,--no-rosegment", f"-L{lib}", "-Wl,--whole-archive"] + whole +
        ["-Wl,--no-whole-archive"] + sorted(glob.glob(f"{lib}/libc16/libc16_*.o")) +
        ["-lc++", "-lc++abi", "-lunwind", "-lc", "-lkernel", f"{lib}/crt1.o"])
open(dst, "w").write(f"""[binaries]
c       = '{bin_}/clang'
cpp     = '{bin_}/clang++'
ar      = '{bin_}/llvm-ar'
strip   = '{bin_}/llvm-strip'
pkg-config = 'pkg-config'
cmake = 'false'

[host_machine]
system     = 'freebsd'
cpu_family = 'x86_64'
cpu        = 'x86_64'
endian     = 'little'

[built-in options]
c_args   = {q(common)}
cpp_args = {q(common)}
c_link_args   = {q(link)}
cpp_link_args = {q(link)}

[properties]
pkg_config_libdir = '{cross}/lib/pkgconfig'
needs_exe_wrapper = true
""")
PY
[[ -s ${CROSS}/orbis.ini ]] || die "cross file not produced"
! grep -qE -- "-isysroot|-isystem|/openorbis/|/orbis-compat/|orbis-tls.ld|freebsd12" "${CROSS}/orbis.ini" \
  || die "cross file names something outside the sysroot: $(grep -oE -- '-isysroot|-isystem|/openorbis/|/orbis-compat/|orbis-tls.ld|freebsd12' "${CROSS}/orbis.ini" | sort -u | tr '\n' ' ')"

printf 'abi      %s\n' "${ABI}"
printf 'tree     %s (%s)\n' "${ORBSDK_MESA_SRC}" "$(git -C "${ORBSDK_MESA_SRC}" rev-parse --short HEAD)"
printf 'build    %s\n' "${BUILD}"

# --- configure: mesa-ps4's own options ------------------------------------------------
BUILD_ID="$(printf 'orbsdk-%s-%s' "$(git -C "${ORBSDK_MESA_SRC}" rev-parse HEAD)" "${ABI}" | shasum -a 256 | cut -c1-40)"
SETUP=(); [[ -f ${BUILD}/build.ninja ]] && SETUP=(--reconfigure)

( cd "${ORBSDK_MESA_SRC}" && nix develop nixpkgs#mesa --command env PKG_CONFIG_PATH= \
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
( cd "${ORBSDK_MESA_SRC}" && nix develop nixpkgs#mesa --command ninja -C "${BUILD}" ) || die "build failed"

for a in src/amd/vulkan/libvulkan_radeon.a; do
  [[ -s ${BUILD}/${a} ]] || die "${a} was not produced"
done

# ⚠ Prove the ABI of what was built, not of what was asked for: compile a probe with the exact
# c_args meson used for the driver and check sizeof(mode_t).
want=2; [[ ${ABI} == wide ]] && want=4
cargs="$(python3 -c "import ast,sys,re; t=open(sys.argv[1]).read(); m=re.search(r'^c_args\s*=\s*(\[.*\])', t, re.M); print(' '.join(ast.literal_eval(m.group(1))))" "${CROSS}/orbis.ini")"
printf '#include <sys/types.h>\n_Static_assert(sizeof(mode_t) == %d, "wrong ABI");\n_Static_assert(__FreeBSD__ == 11, "the triple is not decision-15s");\n' "${want}" > "${WORK}/abi-probe.c"
# shellcheck disable=SC2086
"${ORBSDK_LLVM_BIN}/clang" ${cargs} -fsyntax-only "${WORK}/abi-probe.c" || die "Mesa's c_args are not the ${ABI} ABI"

printf '%s\n' "${ABI}" > "${BUILD}/.orbsdk-${ABI}"
printf 'ok       %s ABI, %s\n' "${ABI}" "$(du -h "${BUILD}/src/amd/vulkan/libvulkan_radeon.a" | cut -f1) libvulkan_radeon.a"

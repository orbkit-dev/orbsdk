#!/usr/bin/env bash
# The predecessor overlay's own checks, run on runtime/libc-fixes and the assembled sysroot. ORB-39.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  4 incomplete
#
# Each check that can pass must also be shown to fail when what it tests is taken away: sizes.c and
# declarations.c against the SDK's headers alone, check-elf.sh against images without parameters, the knob rule against
# its own self-test.
set -euo pipefail
# shellcheck source=../../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

LF="${ORBSDK_ROOT}/runtime/libc-fixes"
SR="${ORBSDK_SYSROOT}"
CC="${ORBSDK_LLVM_BIN}/clang"; CXX="${ORBSDK_LLVM_BIN}/clang++"
[[ -f ${SR}/.orbsdk-sysroot ]] || incomplete "no sysroot; run scripts/build-sysroot.sh"
[[ -s ${ORBSDK_PREFIX}/lib/crt/crt1.o ]] || incomplete "no crt; run scripts/build-runtimes.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

DEFS=(-D__PS4__ -DPS4 -D__ORBIS__ -D_BSD_SOURCE=1)
ON_SYSROOT=(--target=x86_64-unknown-freebsd11 --sysroot="${SR}" "${DEFS[@]}")
SDK_ONLY=(--target=x86_64-unknown-freebsd11 -isysroot "${ORBSDK_SDK}" -isystem "${ORBSDK_SDK}/include" "${DEFS[@]}")

# 1, 2. The corrected sizes and the declarations the SDK omits, and both fail without the corrections.
for t in sizes declarations; do
  "${CC}" "${ON_SYSROOT[@]}" -fsyntax-only "${LF}/test/${t}.c" || die "${t}.c does not compile on the sysroot"
  if "${CC}" "${SDK_ONLY[@]}" -fsyntax-only "${LF}/test/${t}.c" 2>/dev/null; then
    die "${t}.c passes on the SDK's headers alone; the test proves nothing"
  fi
  printf 'ok       %s.c on the sysroot, and it fails on the SDK alone\n' "${t}"
done

# 3. Every header in sysroot/headers stands alone, in C or C++ as its contents require.
n=0
for h in $(cd "${ORBSDK_ROOT}/sysroot/headers" && find . -name '*.h' | sed 's|^\./||' | sort); do
  [[ ${h} == bits/alltypes.h ]] && continue   # musl drives this one; not includable alone
  if grep -qE '^\s*(namespace|template)\b' "${ORBSDK_ROOT}/sysroot/headers/${h}"; then
    printf '#include <%s>\nint main(){return 0;}\n' "${h}" > "${WORK}/one.cpp"
    "${CXX}" "${ON_SYSROOT[@]}" -include orbis_prefix.h -std=c++17 -fsyntax-only "${WORK}/one.cpp" || die "${h} is not self-contained"
  else
    printf '#include <%s>\nint main(void){return 0;}\n' "${h}" > "${WORK}/one.c"
    "${CC}" "${ON_SYSROOT[@]}" -fsyntax-only "${WORK}/one.c" || die "${h} is not self-contained"
  fi
  n=$((n+1))
done
printf 'ok       %d headers are self-contained\n' "${n}"

# 4. orbsdk's crt (ORB-36): a program and a module linked on the sysroot keep the crt contract, and
#    the check refuses the same images without their parameter sections.
[[ -x ${ORBSDK_BIN}/orbis-clang ]] || incomplete "no orbis-clang; run scripts/build-sysroot.sh"
CRTCHK="${ORBSDK_ROOT}/runtime/crt/check-elf.sh"
printf 'int main(void) { return 0; }\n' > "${WORK}/crtexe.c"
printf 'int f(void) { return 42; }\n' > "${WORK}/crtmod.c"
"${ORBSDK_BIN}/orbis-clang" "${WORK}/crtexe.c" -o "${WORK}/crtexe.elf" || die "a program does not link on the sysroot"
"${ORBSDK_BIN}/orbis-clang" -shared "${WORK}/crtmod.c" -o "${WORK}/crtmod.elf" 2>&1 | grep -v 'entry symbol _start' || true
"${CRTCHK}" exe "${WORK}/crtexe.elf" >/dev/null || die "the crt breaks its contract in a program"
"${CRTCHK}" module "${WORK}/crtmod.elf" >/dev/null || die "the crt breaks its contract in a module"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_process_param "${WORK}/crtexe.elf" "${WORK}/crtexe-decoy.elf"
"${ORBSDK_LLVM_BIN}/llvm-objcopy" --remove-section .data.sce_module_param "${WORK}/crtmod.elf" "${WORK}/crtmod-decoy.elf"
! "${CRTCHK}" exe "${WORK}/crtexe-decoy.elf" >/dev/null 2>&1 || die "check-elf.sh passes a program without its process parameters"
! "${CRTCHK}" module "${WORK}/crtmod-decoy.elf" >/dev/null 2>&1 || die "check-elf.sh passes a module without its parameters"
printf 'ok       crt: a program and a module keep the crt contract, and images without it are refused\n'

# 5. Every ORBIS_* knob is read through orbis_env_get, and the rule's own self-test fails as it should.
"${LF}/test/check-env-knobs.sh" --self-test >/dev/null 2>&1 || die "check-env-knobs.sh --self-test failed"
"${LF}/test/check-env-knobs.sh" "${LF}/src" >/dev/null || die "a knob in runtime/libc-fixes/src is read with getenv"
"${LF}/test/check-env-knobs.sh" "${ORBSDK_ROOT}/runtime/liborbis/src" >/dev/null || die "a knob in runtime/liborbis/src is read with getenv"
printf 'ok       every ORBIS_* knob goes through orbis_env_get\n'

# 6. The wide stdio replacements, on the host: a character outside the BMP through a FILE and back.
"${HOST_CC:-cc}" -DORBIS_WCHAR32_TEST -w "${LF}/test/widestdio_host.c" "${LF}/src/orbis_wchar32.c" -o "${WORK}/widestdio_host" \
  || die "widestdio_host did not compile for the host"
"${WORK}/widestdio_host" >/dev/null || die "widestdio_host: $("${WORK}/widestdio_host" | tail -1)"
printf 'ok       wide stdio round-trips U+1F600 on the host\n'

# 7. orbis_malloc.c on the host: threads resizing and freeing blocks, every byte checked (ORB-50).
"${HOST_CC:-cc}" -O2 -w -DPAGE_SIZE=16384 -DMREMAP_MAYMOVE=1 -Dmalloc=om_malloc -Dcalloc=om_calloc -Drealloc=om_realloc -Dfree=om_free \
  -D__bin_chunk=om_bin_chunk -D__malloc_donate=om_malloc_donate -D__malloc_replaced=om_malloc_replaced \
  -c "${LF}/src/orbis_malloc.c" -o "${WORK}/orbis_malloc_host.o" || die "orbis_malloc.c did not compile for the host"
"${HOST_CC:-cc}" -O2 -w "${LF}/test/malloc_host.c" "${WORK}/orbis_malloc_host.o" -lpthread -o "${WORK}/malloc_host" \
  || die "malloc_host did not link"
"${WORK}/malloc_host" >/dev/null || die "malloc_host: the allocator lost or overwrote a block"
printf 'ok       orbis_malloc survives threads resizing and freeing on the host\n'

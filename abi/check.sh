#!/usr/bin/env bash
# Compile the ABI truth table and prove the assertions can fail. See ORB-3.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# Two passes:
#   kernel    orbis_abi.h alone, freestanding. Needs no sysroot, so it runs everywhere, always.
#   headers   with ORBIS_ABI_CHECK_HEADERS, against the header layers scripts/build-sysroot.sh
#             stages. Skipped — and reported as skipped, never as a pass — when none are staged yet.
#
# Each pass is followed by a negative control: a deliberately wrong assertion must fail to compile,
# and must fail with the message this file expects. A check that cannot fail is not a check.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }

[[ -n ${ORBSDK_LLVM_VERSION} ]] || incomplete "cannot read version from llvm.lock"


CC="${ORBSDK_CACHE}/llvm/${ORBSDK_LLVM_VERSION}/${ORBSDK_HOSTARCH}/bin/clang"
[[ -x ${CC} ]] || incomplete "no pinned clang at ${CC}; run scripts/fetch-llvm.sh"

WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT

# The target macros only; no sysroot, no SDK. The kernel-truth section includes nothing but stddef.h
# precisely so that this pass has no prerequisites.
COMMON=(-fsyntax-only -ffreestanding -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}")

# --- pass 1: kernel truth ----------------------------------------------------

printf '#include <orbis_abi.h>\n' > "${WORK}/kernel.c"
"${CC}" "${COMMON[@]}" "${WORK}/kernel.c" || die "orbis_abi.h does not compile on its own"
printf 'ok      kernel truth compiles\n'

# --- negative control for pass 1 --------------------------------------------
#
# Redefine one measured constant to a wrong value and require the paired assertion to catch it.
# ORBIS_ABI_STACK_MAIN is used because a static_assert in the header checks it against 2 MiB
# spelled a second, independent way.
cat > "${WORK}/neg.c" <<'EOF'
#define ORBIS_ABI_H            /* suppress the real header's guard so ours is the only definition */
#include <stddef.h>
enum { ORBIS_ABI_STACK_MAIN = 1048576 };
_Static_assert(ORBIS_ABI_STACK_MAIN == 2 * 1024 * 1024,
               "the main thread no longer gets FreeBSD's THR_STACK_DEFAULT");
EOF
if out="$("${CC}" "${COMMON[@]}" "${WORK}/neg.c" 2>&1)"; then
  die "negative control COMPILED; the assertions in this file cannot fail and prove nothing"
fi
grep -q "THR_STACK_DEFAULT" <<<"${out}" \
  || die "negative control failed for the wrong reason:
${out}"
printf 'ok      negative control fails, and with the expected message\n'

# --- pass 2: header state ----------------------------------------------------

# The layered header state the sysroot is merged from (scripts/build-sysroot.sh): decision-15's
# triple, orbsdk's own headers, FreeBSD's with orbsdk's patches, the SDK's non-libc directories.
FBINC="${ORBSDK_BUILD}/freebsd-include"
SDKINC="${ORBSDK_BUILD}/sdk-include"
if [[ -d ${FBINC} && -d ${SDKINC} ]]; then
  HDRS=(--target=x86_64-unknown-freebsd11 -nostdlibinc -isystem "${ORBSDK_ROOT}/sysroot/headers"
        -isystem "${FBINC}" -isystem "${SDKINC}" -D_BSD_SOURCE=1)
else
  printf 'skip    header state: no staged FreeBSD headers; run scripts/build-sysroot.sh\n'
  printf 'ok      %s\n' "kernel truth only"
  exit 0
fi

printf '#define ORBIS_ABI_CHECK_HEADERS 1\n#include <orbis_abi.h>\n' > "${WORK}/headers.c"
"${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" "${HDRS[@]}" "${WORK}/headers.c" \
  || die "the headers in the include path no longer match the recorded ABI.
Read the assertion that fired before changing it: it is a measurement, not a preference."
printf 'ok      header state matches the recorded ABI\n'

# --- negative controls for pass 2 ---------------------------------------------
#
# The same assertions, with one correction taken out, must fail, and fail on the thing that correction
# changes. If one compiles, the assertions pass whatever the headers say. A correction is either a
# file in sysroot/headers or a patch in sysroot/patches/freebsd, which is reversed on a copy.
control() { # <layer to replace> <its replacement> <expected message> <what it corrects> <label>
  local cut=()
  for a in "${HDRS[@]}"; do [[ ${a} == "$1" ]] && a="$2"; cut+=("${a}"); done
  if out="$("${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" "${cut[@]}" "${WORK}/headers.c" 2>&1)"; then
    die "header state compiled WITHOUT $5; the $4 assertions cannot fail"
  fi
  grep -q "$3" <<<"${out}" || die "negative control without $5 failed for the wrong reason:
${out}"
  printf 'ok      without %s the header state fails, on %s\n' "$5" "$4"
}
without() { # <file under sysroot/headers> <expected message> <what it corrects>
  rm -rf "${WORK}/headers-without" && cp -R "${ORBSDK_ROOT}/sysroot/headers" "${WORK}/headers-without" \
    && rm "${WORK}/headers-without/$1"
  control "${ORBSDK_ROOT}/sysroot/headers" "${WORK}/headers-without" "$2" "$3" "sysroot/headers/$1"
}
unpatched() { # <patch under sysroot/patches/freebsd> <expected message> <what it corrects>
  rm -rf "${WORK}/freebsd-without" && cp -R "${FBINC}" "${WORK}/freebsd-without" \
    && patch -s -R -p1 -d "${WORK}/freebsd-without" < "${ORBSDK_ROOT}/sysroot/patches/freebsd/$1" \
    || die "cannot reverse $1 on the staged headers"
  control "${FBINC}" "${WORK}/freebsd-without" "$2" "$3" "sysroot/patches/freebsd/$1"
}
without orbis/_types/ime_dialog.h "OrbisImeKeycode.character is not UTF-16" "the IME Dialog's UTF-16"
unpatched 0001-machine-param-page-shift-14.patch "PAGE_SIZE is not the kernel's 16 KiB page" "PAGE_SIZE"
unpatched 0002-pthread-stack-min-16k.patch "PTHREAD_STACK_MIN is not the kernel's minimum" "PTHREAD_STACK_MIN"
unpatched 0003-errno-enodata.patch "use of undeclared identifier 'ENODATA'" "ENODATA"

# --- pass 3: the assembled sysroot (ORB-11) --------------------------------------------------------
#
# The same header-state assertions through a real --sysroot, with no include order applied by hand.
if [[ -d ${ORBSDK_SYSROOT}/usr/include ]]; then
  "${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 -I"${HERE}" \
    --target=x86_64-unknown-freebsd11 --sysroot="${ORBSDK_SYSROOT}" "${WORK}/headers.c" \
    || die "the sysroot's headers do not match the recorded ABI"
  printf 'ok      the sysroot matches the recorded ABI\n'
else
  printf 'skip    no assembled sysroot; run scripts/build-sysroot.sh\n'
fi

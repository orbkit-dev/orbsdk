#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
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
        -isystem "${FBINC}" -isystem "${SDKINC}")
  # orbsdk's ime_dialog.h includes OpenOrbis's by the name that it has in the sysroot (sysroot/orbis-headers.txt).
  HDRS+=(-isystem "${ORBSDK_SYSROOT}/usr/include/orbis/_types")
else
  printf 'skip    header state: no staged FreeBSD headers; run scripts/build-sdk.sh\n'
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
  rm -rf "${WORK}/headers-without" && mkdir "${WORK}/headers-without" \
    && cp -R "${ORBSDK_ROOT}/sysroot/headers/." "${WORK}/headers-without" \
    && rm "${WORK}/headers-without/$1"
  control "${ORBSDK_ROOT}/sysroot/headers" "${WORK}/headers-without" "$2" "$3" "sysroot/headers/$1"
}
unpatched() { # <patch under sysroot/patches/freebsd> <expected message> <what it corrects>
  rm -rf "${WORK}/freebsd-without" && mkdir "${WORK}/freebsd-without" \
    && cp -R "${FBINC}/." "${WORK}/freebsd-without" \
    && patch -s -R -p1 -d "${WORK}/freebsd-without" < "${ORBSDK_ROOT}/sysroot/patches/freebsd/$1" \
    || die "cannot reverse $1 on the staged headers"
  control "${FBINC}" "${WORK}/freebsd-without" "$2" "$3" "sysroot/patches/freebsd/$1"
}
without orbis/_types/ime_dialog.h "OrbisImeKeycode.character is not UTF-16" "the IME Dialog's UTF-16"
unpatched 0001-machine-param-page-shift-14.patch "PAGE_SIZE is not the kernel's 16 KiB page" "PAGE_SIZE"
unpatched 0002-pthread-stack-min-16k.patch "PTHREAD_STACK_MIN is not the kernel's minimum" "PTHREAD_STACK_MIN"
unpatched 0003-errno-enodata.patch "use of undeclared identifier 'ENODATA'" "ENODATA"
unpatched 0006-ucontext-machine-context.patch "uc_mcontext is not where the kernel writes it" "the signal frame"

# --- pass 2b: every recorded number is load-bearing ------------------------------------------------
#
# The controls above take a correction away from the HEADERS. These take a number away from the
# MEASUREMENT: one recorded constant is changed to a wrong value on a copy of orbis_abi.h, and the
# compile must fail on that constant's own assertion.
#
# ⚠ WITHOUT THIS, A CONSTANT WITH NO ASSERTION LOOKS EXACTLY LIKE ONE THAT PASSES. That is what
# ORB-75 found: ORBIS_ABI_KEVENT_SIZE had sat here since ORB-9 with nothing comparing it to
# sizeof(struct kevent), struct dirent had no assertion at all, and ORBIS_ABI_ETIMEDOUT — the constant
# whose mismatch already broke every timed wait once — was recorded and unchecked. The suite was green
# throughout. One entry per category below, because the failure is a missing line rather than a wrong
# one, and a category with no entry is where the next missing line will be.
#
# The first control also proves the controls themselves: it perturbs the guard rather than a
# measurement, so if the harness ever stops reaching the assertions, this is the line that says so.
perturb() { # <sed expression> <expected message> <label>
  rm -rf "${WORK}/perturb" && mkdir -p "${WORK}/perturb"
  sed "$1" "${HERE}/orbis_abi.h" > "${WORK}/perturb/orbis_abi.h"
  cmp -s "${HERE}/orbis_abi.h" "${WORK}/perturb/orbis_abi.h" \
    && die "the control for $3 changed nothing — its sed expression no longer matches the file"
  if out="$("${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${WORK}/perturb" "${HDRS[@]}" \
            "${WORK}/headers.c" 2>&1)"; then
    die "orbis_abi.h still compiles with $3 changed to a wrong value: nothing asserts it"
  fi
  grep -q "$2" <<<"${out}" || die "the control for $3 failed for the wrong reason:
${out}"
  printf 'ok      %s is asserted, not merely recorded\n' "$3"
}
perturb 's|#endif /\* ORBIS_ABI_H \*/|_Static_assert(0, "the perturbation harness reaches the file");\
#endif /* ORBIS_ABI_H */|' \
        "the perturbation harness reaches the file" "the harness itself"
perturb 's/ORBIS_ABI_DIRENT_NAME        = 8/ORBIS_ABI_DIRENT_NAME        = 24/' \
        "d_name moved" "struct dirent's layout"
perturb 's/ORBIS_ABI_DIRENT_FILENO_SIZE = 4/ORBIS_ABI_DIRENT_FILENO_SIZE = 8/' \
        "ino_t is 64-bit" "the width of ino_t"
perturb 's/ORBIS_ABI_KEVENT_SIZE        = 32/ORBIS_ABI_KEVENT_SIZE        = 64/' \
        "struct kevent is not the 32 bytes" "struct kevent's size"
perturb 's/ORBIS_ABI_STAT_SIZE   = 0x48/ORBIS_ABI_STAT_SIZE   = 0x50/' \
        "st_size moved" "struct stat's layout"
perturb 's/ORBIS_ABI_ETIMEDOUT = 60/ORBIS_ABI_ETIMEDOUT = 110/' \
        "ETIMEDOUT is Linux's 110 again" "ETIMEDOUT"
perturb 's/ORBIS_ABI_MAP_PRIVATE_ANON = 0x1002/ORBIS_ABI_MAP_PRIVATE_ANON = 0x22/' \
        "MAP_PRIVATE|MAP_ANON is Linux's 0x22 again" "mmap's flag tuple"
perturb 's/ORBIS_ABI_CLOCKID_MONOTONIC = 4/ORBIS_ABI_CLOCKID_MONOTONIC = 1/' \
        "CLOCK_MONOTONIC is not the kernel's 4" "the monotonic clock id"
perturb 's/ORBIS_ABI_SIGUSR1   = 30/ORBIS_ABI_SIGUSR1   = 10/' \
        "SIGUSR1 is not the kernel's" "the signal numbering"
perturb 's/ORBIS_ABI_UC_FPSTATE      = 0x140/ORBIS_ABI_UC_FPSTATE      = 0x120/' \
        "mc_fpstate moved" "the signal frame"
perturb 's/ORBIS_ABI_STACK_MIN     = 16384/ORBIS_ABI_STACK_MIN     = 2048/' \
        "PTHREAD_STACK_MIN is not the kernel's minimum" "PTHREAD_STACK_MIN"

# --- pass 3: the assembled sysroot (ORB-11) --------------------------------------------------------
#
# The same header-state assertions through a real --sysroot, with no include order applied by hand.
if [[ -d ${ORBSDK_SYSROOT}/usr/include ]]; then
  "${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" \
    --target=x86_64-unknown-freebsd11 --sysroot="${ORBSDK_SYSROOT}" "${WORK}/headers.c" \
    || die "the sysroot's headers do not match the recorded ABI"
  printf 'ok      the sysroot matches the recorded ABI\n'
else
  printf 'skip    no assembled sysroot; run scripts/build-sdk.sh\n'
fi

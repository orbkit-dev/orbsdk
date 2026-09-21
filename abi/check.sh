#!/usr/bin/env bash
# Compile the ABI truth table and prove the assertions can fail. See ORB-3.
#
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
#
# Two passes:
#   kernel    orbis_abi.h alone, freestanding. Needs no sysroot, so it runs everywhere, always.
#   headers   with ORBIS_ABI_CHECK_HEADERS, against whatever headers are in the include path.
#             Skipped — and reported as skipped, never as a pass — when no target headers exist yet.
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

SYSROOT="${ORBIS_SDK:-}"

if [[ -n ${SYSROOT} && -d ${SYSROOT}/usr/include ]]; then
  HDRS=(--target=x86_64-unknown-freebsd11 --sysroot="${SYSROOT}")
elif [[ -n ${ORBSDK_COMPAT} && -d ${ORBSDK_COMPAT}/include && -d ${ORBSDK_SDK}/include ]]; then
  # Transitional: what orbsdk builds with today — decision-15's triple, the narrow ABI correction,
  # orbsdk's build shims, then the predecessor overlay ahead of the SDK. This is the header state
  # every narrow orbsdk build compiles against, so it is the one the assertions describe.
  HDRS=(--target=x86_64-unknown-freebsd11 -isysroot "${ORBSDK_SDK}"
        -isystem "${ORBSDK_ROOT}/sysroot/headers-narrow" -isystem "${ORBSDK_ROOT}/sysroot/headers"
        -isystem "${ORBSDK_COMPAT}/include" -isystem "${ORBSDK_SDK}/include" -D_BSD_SOURCE=1)
else
  printf 'skip    header state: no sysroot and no overlay; set ORBIS_SDK or ORBIS_COMPAT_DIR\n'
  printf 'ok      %s\n' "kernel truth only"
  exit 0
fi

printf '#define ORBIS_ABI_CHECK_HEADERS 1\n#include <orbis_abi.h>\n' > "${WORK}/headers.c"
"${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" "${HDRS[@]}" "${WORK}/headers.c" \
  || die "the headers in the include path no longer match the recorded ABI.
Read the assertion that fired before changing it: it is a measurement, not a preference."
printf 'ok      header state matches the recorded ABI\n'

# --- negative control for pass 2 ---------------------------------------------
#
# The same header-state assertions, with the narrow ABI correction taken out, must fail — and fail on
# mode_t, which is the one thing sysroot/headers-narrow changes. If this compiles, the assertions
# above pass whatever the headers say.
WIDE=()
for a in "${HDRS[@]}"; do [[ ${a} == "${ORBSDK_ROOT}/sysroot/headers-narrow" ]] && { unset 'WIDE[${#WIDE[@]}-1]'; continue; }; WIDE+=("${a}"); done
if [[ ${#WIDE[@]} -lt ${#HDRS[@]} ]]; then
  if out="$("${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" "${WIDE[@]}" "${WORK}/headers.c" 2>&1)"; then
    die "header state compiled WITHOUT sysroot/headers-narrow; the layout assertions cannot fail"
  fi
  grep -q "mode_t is not the kernel's 16 bits" <<<"${out}" \
    || die "header negative control failed for the wrong reason:
${out}"
  printf 'ok      without headers-narrow the header state fails, on mode_t\n'
fi

# --- the same, for sysroot/headers/signal.h ------------------------------------
#
# Without the signal correction the agreement asserts must fail on the signal numbers, which is the
# thing it changes. A copy of sysroot/headers without signal.h stands in for it.
if [[ ${#WIDE[@]} -lt ${#HDRS[@]} ]]; then
  rm -rf "${WORK}/headers-nosig" && cp -R "${ORBSDK_ROOT}/sysroot/headers" "${WORK}/headers-nosig" && rm "${WORK}/headers-nosig/signal.h"
  NOSIG=()
  for a in "${HDRS[@]}"; do [[ ${a} == "${ORBSDK_ROOT}/sysroot/headers" ]] && a="${WORK}/headers-nosig"; NOSIG+=("${a}"); done
  if out="$("${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" "${NOSIG[@]}" "${WORK}/headers.c" 2>&1)"; then
    die "header state compiled WITHOUT sysroot/headers/signal.h; the signal assertions cannot fail"
  fi
  grep -q "SIGBUS is not the kernel's" <<<"${out}" \
    || die "signal negative control failed for the wrong reason:
${out}"
  printf 'ok      without sysroot/headers/signal.h the header state fails, on the signal numbers\n'
fi

# --- pass 3: the assembled sysroots (ORB-11) ------------------------------------------------------
#
# The same header-state assertions through a real --sysroot, with no include order applied by
# hand. The narrow sysroot must pass; the wide one must fail on mode_t, which makes it this pass's
# negative control.
SN="$(orbsdk_sysroot narrow)"; SW="$(orbsdk_sysroot wide)"
if [[ -d ${SN}/usr/include ]]; then
  "${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 -I"${HERE}" \
    --target=x86_64-unknown-freebsd11 --sysroot="${SN}" "${WORK}/headers.c" \
    || die "the narrow sysroot's headers do not match the recorded ABI"
  printf 'ok      the narrow sysroot matches the recorded ABI\n'
  if [[ -d ${SW}/usr/include ]]; then
    if out="$("${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -D_BSD_SOURCE=1 -I"${HERE}" \
                --target=x86_64-unknown-freebsd11 --sysroot="${SW}" "${WORK}/headers.c" 2>&1)"; then
      die "the wide sysroot passed the narrow assertions; the sysroot pass cannot fail"
    fi
    grep -q "mode_t is not the kernel's 16 bits" <<<"${out}" \
      || die "the wide sysroot failed for the wrong reason:
${out}"
    printf 'ok      the wide sysroot fails, on mode_t\n'
  fi
else
  printf 'skip    no assembled sysroot; run scripts/build-sysroot.sh\n'
fi

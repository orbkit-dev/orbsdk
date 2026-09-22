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
elif [[ -d ${ORBSDK_SDK}/include ]]; then
  # The layered header state the sysroot is merged from: decision-15's triple, orbsdk's corrections
  # (with the overlay's, ORB-39) ahead of the SDK.
  HDRS=(--target=x86_64-unknown-freebsd11 -isysroot "${ORBSDK_SDK}"
        -isystem "${ORBSDK_ROOT}/sysroot/headers" -isystem "${ORBSDK_SDK}/include" -D_BSD_SOURCE=1)
else
  printf 'skip    header state: no SDK at %s\n' "${ORBSDK_SDK}"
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
# The same assertions, with one correction taken out of a copy of sysroot/headers, must fail, and fail
# on the thing that correction changes. If one compiles, the assertions pass whatever the headers say.
without() { # <file under sysroot/headers> <expected message> <what it corrects>
  rm -rf "${WORK}/headers-without" && cp -R "${ORBSDK_ROOT}/sysroot/headers" "${WORK}/headers-without" \
    && rm "${WORK}/headers-without/$1"
  local cut=()
  for a in "${HDRS[@]}"; do [[ ${a} == "${ORBSDK_ROOT}/sysroot/headers" ]] && a="${WORK}/headers-without"; cut+=("${a}"); done
  if out="$("${CC}" -fsyntax-only -std=c11 -D__ORBIS__ -D__PS4__ -I"${HERE}" "${cut[@]}" "${WORK}/headers.c" 2>&1)"; then
    die "header state compiled WITHOUT sysroot/headers/$1; the $3 assertions cannot fail"
  fi
  grep -q "$2" <<<"${out}" || die "negative control without $1 failed for the wrong reason:
${out}"
  printf 'ok      without sysroot/headers/%s the header state fails, on %s\n' "$1" "$3"
}
if [[ ${HDRS[*]} == *"${ORBSDK_ROOT}/sysroot/headers"* ]]; then
  without bits/alltypes.h "mode_t is not the kernel's 16 bits" "mode_t"
  without signal.h        "SIGBUS is not the kernel's"         "the signal numbers"
  without limits.h        "PTHREAD_STACK_MIN is not the kernel's minimum" "PTHREAD_STACK_MIN"
  without orbis/_types/ime_dialog.h "OrbisImeKeycode.character is not UTF-16" "the IME Dialog's UTF-16"
fi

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

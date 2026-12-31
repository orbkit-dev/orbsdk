#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# <root>/bin: the pinned clang under the console's name, with config files that hold every compile and link flag. Called
# by build-sysroot.sh. doc-16.
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

T="${ORBSDK_TARGET}"
SHARE="${ORBSDK_BUILD}/share/orbsdk"
rm -rf "${ORBSDK_BIN:?}"; mkdir -p "${ORBSDK_BIN}" "${SHARE}"

for f in clang cmake elf pkg-config; do cp "${ORBSDK_ROOT}/toolchain/${f}" "${ORBSDK_BIN}/${T}-${f}"; done
ln -s "${T}-clang" "${ORBSDK_BIN}/${T}-clang++"
sed "s/@TARGET@/${T}/g" "${ORBSDK_ROOT}/toolchain/cross.ini" > "${ORBSDK_BIN}/${T}.ini"
ln -s "$(dirname "${ORBSDK_LLVM_BIN}")" "${ORBSDK_BIN}/llvm"
for t in ar ranlib strip nm objcopy; do ln -s "llvm/bin/llvm-${t}" "${ORBSDK_BIN}/${T}-${t}"; done
# Where these directories are in an installed SDK.
for d in cmake tools; do ln -sfn "${ORBSDK_ROOT}/${d}" "${SHARE}/${d}"; done

# The functions of liborbsdk-overrides.a. The C library or libkernel has each of these too; -u makes the linker look for
# it before it reads the archives, and it takes the first one, which is ours. decision-20.
OVERRIDES=(
  abort __assert __abort_message                                           # say why in the console's log
  open unlink rename stat lstat mkdir rmdir access chmod truncate utimes   # relative paths (doc-6)
  timer_create timer_settime timer_gettime timer_getoverrun timer_delete   # SIGEV_THREAD (doc-24)
  pthread_create                                                           # the stack and the signal stack
  __orbsdk_pages_map                                                       # malloc's pages (doc-25)
  dlopen dlclose dlsym dlerror dladdr                                      # libkernel's refuse a title (doc-15)
  accept4 pipe2 fcntl ioctl                                                # what the kernel refuses (doc-20)
)
LIB='<CFGDIR>/../sysroot/usr/lib'
LINK=(-m,elf_x86_64 --script="${LIB}/ldscripts/${T}.ld" -z,max-page-size=0x4000 --eh-frame-hdr --no-rosegment
      -z,nodynamic-undefined-weak)   # a weak reference that nothing has is 0, not an import
if [[ ${T} == orbis ]]; then LINK+=(--wrap=socket --wrap=socketpair)   # SOCK_CLOEXEC and SOCK_NONBLOCK (doc-20)
else LINK+=(--hash-style=sysv); fi
for n in "${OVERRIDES[@]}"; do LINK+=("-u,${n}"); done
LINK+=(-lc++ -lc++abi -lunwind -lm -lstdthreads -lc -lclang_rt.builtins-x86_64 -lkernel
       --push-state,--as-needed -lSceNet -lSceRandom -lSceSysmodule -lSceSystemService --pop-state)

# These two come before the program's own libraries: its -lc would give the C library's version of these functions.
FIRST=(-L"${LIB}" -lorbsdk-overrides -lorbis)

# $ puts an option after the program's own objects. -l and -L go through -Wl because clang's driver sometimes crashed on
# them in a config file (doc-33).
linker() { local a; for a in "$@"; do printf '$-Wl,%s\n' "${a}"; done; }
first() { local a; for a in "${FIRST[@]}"; do printf -- '-Wl,%s\n' "${a}"; done; }

cat > "${ORBSDK_BIN}/${T}-common.cfg" <<CFG
--target=x86_64-unknown-freebsd11
--sysroot=<CFGDIR>/../sysroot
-fPIC -funwind-tables ${ORBSDK_DEFS}
-nostdlib -fuse-ld=lld
CFG
{
  printf '@%s-common.cfg\n-pie\n' "${T}"
  first
  linker "${LINK[@]}"
  [[ ${T} == orbis ]] || linker -lorbsdk-need-libc
  printf '$%s/crt1.o\n' "${LIB}"
} > "${ORBSDK_BIN}/${T}-exe.cfg"
{
  # -shared, not -pie, so that a module's thread-local variables are the loader's to place; -Bsymbolic keeps its other
  # symbols its own (decision-24).
  printf '@%s-common.cfg\n-shared\n' "${T}"
  first
  linker -Bsymbolic --no-undefined "${LINK[@]}"
  printf '$%s/crtlib.o\n$%s/crttls.o\n' "${LIB}" "${LIB}"
} > "${ORBSDK_BIN}/${T}-module.cfg"
for k in exe module; do printf '@%s-%s.cfg\n-include orbis_prefix.h\n' "${T}" "${k}" > "${ORBSDK_BIN}/${T}-${k}++.cfg"; done

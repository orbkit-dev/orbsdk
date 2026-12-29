#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the portlibs into their prefix, and check the prefix against the recipes. decision-17, doc-13.
#
#   tools/orbis-portlib.sh list
#   tools/orbis-portlib.sh show <name>
#   tools/orbis-portlib.sh build <name>|--all     build on the current sysroot, install, stamp
#   tools/orbis-portlib.sh check <name>|--all     the prefix matches the recipe and the sysroot ABI
#
# Recipes are ports/<name>.recipe. Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -uo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"

REG="${ORBSDK_ROOT}/ports"
PREFIX="${ORBSDK_PORTLIBS}"
STAMPS="${PREFIX}/share/orbsdk/portlibs"
TOOLCHAIN="${ORBSDK_TOOLCHAIN}"
# The build lines read these.
export ORBSDK_TARGET ORBSDK_ROOT ORBSDK_WORK ORBSDK_PORTLIBS ORBSDK_MESA_SRC ORBSDK_MESA_BUILD ORBSDK_SDL2_SRC ORBSDK_SYSROOT

ok()  { printf '  ok       %s\n' "$*"; }
err() { printf '  FAILED   %s\n' "$*" >&2; RC=1; }
RC=0
TMPROOT="$(mktemp -d)"; trap 'rm -rf "$TMPROOT"' EXIT

rget()  { sed -n "s/[[:space:]]*#.*//; s/^$2:[[:space:]]*//p" "$1" | sed '/^[[:space:]]*$/d' | head -1; }
rlist() { sed -n "s/^$2:[[:space:]]*//p" "$1" | sed 's/[[:space:]]#.*//; /^[[:space:]]*$/d'; }
recipe() { local f="$REG/$1.recipe"; [[ -f $f ]] || { echo "no recipe ports/$1.recipe" >&2; exit 2; }; printf '%s\n' "$f"; }
# A recipe with a targets: line is only for those consoles.
for_target() { local t; t="$(rget "$REG/$1.recipe" targets)"; [[ -z $t || " $t " == *" ${ORBSDK_TARGET} "* ]]; }
names() { local n; while read -r n; do if for_target "$n"; then printf '%s\n' "$n"; fi; done < <((cd "$REG" && ls ./*.recipe 2>/dev/null | sed 's|^\./||; s|\.recipe$||') | LC_ALL=C sort); }
abi() {
  [[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || { echo "no sysroot ABI stamp; run scripts/build-sysroot.sh" >&2; exit 4; }
  cat "${ORBSDK_SYSROOT}/.orbsdk-abi"
}

cmd_list() {
  printf '%-12s %-14s %s\n' PORTLIB VERSION UPSTREAM
  local n; while read -r n; do printf '%-12s %-14s %s\n' "$n" "$(rget "$REG/$n.recipe" version)" "$(rget "$REG/$n.recipe" upstream)"; done < <(names)
}

cmd_show() {
  local f; f="$(recipe "$1")"
  local k; for k in upstream ref fork pin patches source depends built-by version find-package; do
    printf '%-13s %s\n' "$k:" "$(rget "$f" "$k")"
  done
  printf 'build:\n'; rlist "$f" build | sed 's/^/  /'
}

# --- build -----------------------------------------------------------------------------------------
BUILT=" "
build_one() {
  local name="$1" f owner dep line
  [[ $BUILT == *" $name "* ]] && return 0
  f="$(recipe "$name")"
  for_target "$name" || { err "$name is not built for ${ORBSDK_TARGET}"; return 1; }
  owner="$(rget "$f" built-by)"
  if [[ -n $owner ]]; then build_one "$owner" || return 1; BUILT+="$name "; return 0; fi
  local deps; deps="$(rlist "$f" depends; rlist "$f" "depends-${ORBSDK_TARGET}")"
  for dep in $deps; do build_one "$dep" || return 1; done
  printf '== build %s\n' "$name"
  # ⚠ A BUILD DIRECTORY THAT SURVIVES A SYSROOT CHANGE IS A PORTLIB COMPILED AGAINST THE OLD HEADERS.
  # Neither meson nor CMake can see it: the sysroot path does not change, only what is inside it, so
  # the generator finds every object up to date and relinks the archive from objects that carry the
  # previous C library's struct layouts. It is checked against the stamp rather than always wiped,
  # because a full Mesa build is 20 minutes and an incremental one is seconds. ORB-58, decision-17.
  local bdir stamped
  bdir="$(rget "$f" build-dir)"
  stamped="$(head -1 "$STAMPS/$name.abi" 2>/dev/null || true)"
  if [[ -n $bdir ]]; then
    bdir="$(eval "printf '%s' \"$bdir\"")"
    if [[ -d $bdir && -n $stamped && $stamped != "$(abi)" ]]; then
      printf '   the sysroot ABI changed (%s -> %s); removing %s\n' "$stamped" "$(abi)" "$bdir"
      rm -rf "$bdir"
    fi
  elif [[ -n $stamped && $stamped != "$(abi)" ]]; then
    err "$name: the sysroot ABI changed and the recipe has no build-dir: to remove"
    return 1
  fi
  # Dropped BEFORE the build, so a build that fails partway cannot leave the previous stamp behind
  # looking like a current one. It is rewritten only after every recipe line has succeeded.
  rm -f "$STAMPS/$name.abi"
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    printf '   %s\n' "$line"
    # ⚠ THE ONE ESCAPE FROM THE STALE-ABI CHECK, and it has to be here: cmake/orbsdk.cmake raises a
    # FATAL_ERROR when a portlib's stamp does not match the sysroot, which is exactly the state a
    # portlib is in WHILE it is being rebuilt onto a new sysroot. Set only for the recipe's own
    # commands, never exported.
    ORBSDK_PORTLIBS_UNCHECKED=1 bash -c "set -euo pipefail; $line" </dev/null || { err "$name: $line"; return 1; }
  done < <(rlist "$f" build)
  mkdir -p "$STAMPS"
  local n; while read -r n; do
    if [[ $n == "$name" || $(rget "$REG/$n.recipe" built-by) == "$name" ]]; then
      { abi; echo "target: ${ORBSDK_TARGET}"; } > "$STAMPS/$n.abi"; ok "$n stamped with sysroot ABI $(abi)"; BUILT+="$n "
    fi
  done < <(names)
}

cmd_build() {
  mkdir -p "$PREFIX"
  if [[ $1 == --all ]]; then
    local n; for n in $(names); do build_one "$n" || break; done
  else
    build_one "$1"
  fi
  (( RC == 0 )) || return 1
  cmd_check "$1"
}

# --- check -----------------------------------------------------------------------------------------
# Resolve the package the way a consumer would, and require every path it hands out to be in the prefix.
check_resolves() {
  local name="$1" f="$2" pkg d v out e bad
  pkg="$(rget "$f" find-package)"; [[ -n $pkg ]] || return 0
  mapfile -t vars < <(rlist "$f" resolves)
  (( ${#vars[@]} )) || return 0
  d="$TMPROOT/resolve.$name"; mkdir -p "$d"
  { echo 'cmake_minimum_required(VERSION 3.16)'; echo 'project(orbsdk_portlib_resolve C)'
    echo "find_package($pkg CONFIG REQUIRED)"
    for v in "${vars[@]}"; do echo "message(STATUS \"portlib-resolve: $v=\${$v}\")"; done; } > "$d/CMakeLists.txt"
  if ! cmake -S "$d" -B "$d/b" -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" </dev/null >"$d/log" 2>&1; then
    err "$name: find_package($pkg CONFIG REQUIRED) does not configure against $PREFIX"
    grep -E 'CMake Error|orbsdk:|Could NOT find' "$d/log" | head -4 | sed 's/^/           /' >&2
    return 0
  fi
  for v in "${vars[@]}"; do
    out="$(sed -n "s/^-- portlib-resolve: $v=//p" "$d/log" | head -1)"
    [[ -n $out ]] || { err "$name: the package sets no $v"; continue; }
    bad=""
    while IFS= read -r e; do
      [[ $e == /* && $e != "$PREFIX" && $e != "$PREFIX"/* ]] && bad+=" $e"
    done < <(tr ';' '\n' <<<"$out")
    if [[ -n $bad ]]; then err "$name: $v resolves outside the prefix:$bad"; else ok "$name: $v in the prefix"; fi
  done
}

check_one() {
  local name="$1" f p n=0 missing=0 want got vf src pin head stamp tgt
  f="$(recipe "$name")"
  printf '== check %s\n' "$name"
  while read -r p; do
    [[ -n $p ]] || continue; n=$((n+1))
    compgen -G "$PREFIX/$p" >/dev/null || { err "$name: $p is not in the prefix"; missing=$((missing+1)); }
  done < <(rlist "$f" provides)
  (( missing )) || ok "$name: all $n files are in the prefix"
  want="$(rget "$f" version)"; vf="$(rget "$f" version-from)"
  if [[ -n $want && -n $vf ]]; then
    got="$(sed -n 's/^Version:[[:space:]]*//p' "$PREFIX/$vf" 2>/dev/null | head -1)"
    [[ $got == "$want" ]] && ok "$name: version $got" || err "$name: the recipe says $want and $vf says '${got:-nothing}'"
  fi
  stamp="$(head -1 "$STAMPS/$name.abi" 2>/dev/null || true)"
  if [[ -z $stamp ]]; then err "$name: no ABI stamp; it was not installed by orbis-portlib build"
  elif [[ $stamp != "$(abi)" ]]; then err "$name: built on sysroot ABI $stamp, the sysroot is $(abi)"
  else ok "$name: built on this sysroot's ABI"; fi
  # A stamp without a target is from before ORB-96, when there was one.
  tgt="$(sed -n 's/^target: //p' "$STAMPS/$name.abi" 2>/dev/null || true)"
  [[ ${tgt:-orbis} == "${ORBSDK_TARGET}" ]] || err "$name: built for ${tgt:-orbis}, and the target is ${ORBSDK_TARGET}"
  check_resolves "$name" "$f"
  # A moved checkout is information, not a failure: the recipe may have aged.
  pin="$(rget "$f" pin)"; src="$(eval printf '%s' "\"$(rget "$f" source)\"" 2>/dev/null || true)"
  if [[ -n $pin && -d $src/.git || -n $pin && -f $src/.git ]]; then
    head="$(git -C "$src" rev-parse HEAD 2>/dev/null || true)"
    [[ $head == "$pin" ]] || printf '  note     %s: the checkout is at %s, the recipe was written against %s\n' "$name" "${head:0:12}" "${pin:0:12}"
  fi
}

check_unclaimed() {
  local claimed="$TMPROOT/claimed" g c hit extra=""
  : > "$claimed"; local n; while read -r n; do rlist "$REG/$n.recipe" provides >> "$claimed"; done < <(names)
  while IFS= read -r g; do
    hit=0; while IFS= read -r c; do case "$g" in $c) hit=1; break ;; esac; done < "$claimed"
    (( hit )) || extra+=" $g"
  done < <(cd "$PREFIX" && ls lib/*.a lib/pkgconfig/*.pc 2>/dev/null)
  if [[ -n $extra ]]; then printf '  note     in the prefix and claimed by no recipe:%s\n' "$extra"; else ok "every archive and .pc in the prefix is claimed"; fi
}

# The sysroot must not answer a question the prefix answers. A portlib is authoritative only when
# nothing else replies first, and the sysroot always replies first: its usr/include is on the default
# include path because of --sysroot and its usr/lib on the default library path, while the prefix
# reaches a compile only as an -I and a -L, through find_package or pkg-config. So a path in both
# trees belongs to the sysroot for every build that does not ask by name, and the prefix's copy is
# decoration.
#
# ⚠ THIS IS NOT A STYLE RULE, IT IS ORB-74 WRITTEN AS A TEST. The sysroot carried the SDK's SDL2
# 2.0.9 beside this prefix's 2.32.10 — 89 headers, not one of them identical, plus libSDL2.a in both
# trees. `#include <SDL2/SDL.h>` with -lSDL2 compiled and linked clean against the older pair, and
# nothing objected: both trees were complete, so the ABI stamp (decision-17) hashed consistently,
# find_package(SDL2) resolved inside the prefix, and only a version macro told the two apart. The
# check is deliberately by path rather than by name, because the next one will not be SDL.
check_shadow() {
  local rel s hdr=0 lib=0 shown=0 n same
  if [[ -d $PREFIX/include ]]; then
    while IFS= read -r rel; do
      s="${ORBSDK_SYSROOT}/usr/include/${rel}"
      [[ -e $s ]] || continue
      hdr=$((hdr+1))
      if (( shown < 3 )); then
        cmp -s "$s" "$PREFIX/include/$rel" && same="the same bytes" || same="different bytes"
        err "the sysroot answers include/${rel} first (${same})"; shown=$((shown+1))
      fi
    done < <(cd "$PREFIX/include" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
    (( hdr > shown )) && printf '           and %d more header%s\n' "$((hdr - shown))" "$([[ $((hdr - shown)) -eq 1 ]] || echo s)" >&2
  fi
  # A -l name, not a path: the sysroot's import stubs are .so and take -lfoo from a libfoo.a as surely
  # as another archive would. build-sysroot.sh makes the same check inside the sysroot alone.
  for rel in "$PREFIX"/lib/*.a; do
    [[ -e $rel ]] || break
    n="$(basename "$rel" .a)"; n="${n#lib}"
    for s in "${ORBSDK_SYSROOT}/usr/lib/lib${n}.a" "${ORBSDK_SYSROOT}/usr/lib/lib${n}.so"; do
      [[ -e $s ]] || continue
      lib=$((lib+1)); err "-l${n} resolves in the sysroot too ($(basename "$s")), so the link line decides which"
    done
  done
  (( hdr || lib )) || ok "nothing in the prefix is shadowed by the sysroot"
}

cmd_check() {
  [[ -d $PREFIX ]] || { echo "no portlibs prefix at $PREFIX; run tools/orbis-portlib.sh build --all" >&2; return 1; }
  if [[ $1 == --all ]]; then
    local n; while read -r n; do check_one "$n"; done < <(names); check_unclaimed; check_shadow
  else
    check_one "$1"
  fi
  (( RC == 0 )) && printf 'ok       %s matches the recipes and sysroot ABI %s\n' "$PREFIX" "$(abi)"
  return "$RC"
}

case "${1:-}" in
  list)  cmd_list ;;
  show)  [[ $# -eq 2 ]] || exit 2; cmd_show "$2" ;;
  build) [[ $# -eq 2 ]] || exit 2; cmd_build "$2" ;;
  check) [[ $# -eq 2 ]] || exit 2; cmd_check "$2" ;;
  *)     sed -n '5,12p' "$0"; exit 2 ;;
esac

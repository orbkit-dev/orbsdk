#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Build the portlibs into their prefix, and check the prefix against the recipes. decision-17, doc-13.
#
#   tools/orbis-portlib.sh list
#   tools/orbis-portlib.sh show <name>
#   tools/orbis-portlib.sh build <name>|--all     build on the current sysroot, install, stamp
#   tools/orbis-portlib.sh check <name>|--all [--pinned]
#                                                 the prefix matches the recipe and the sysroot ABI; --pinned: and
#                                                 was built from the commit that the recipe pins, unchanged
#
# Recipes are ports/libraries/<name>.recipe. Exit codes: 0 ok · 1 failed · 2 usage · 4 incomplete
set -uo pipefail
# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/env.sh"
# shellcheck source=../scripts/stale-build.sh
source "${ORBSDK_ROOT}/scripts/stale-build.sh"

REG="${ORBSDK_ROOT}/ports/libraries"
PREFIX="${ORBSDK_PORTLIBS}"
STAMPS="${PREFIX}/share/orbsdk/portlibs"
TOOLCHAIN="${ORBSDK_TOOLCHAIN}"
# The build lines read these.
export ORBSDK_TARGET ORBSDK_ROOT ORBSDK_TOOLCHAIN ORBSDK_NIXPKGS ORBSDK_WORK ORBSDK_PORTLIBS ORBSDK_MESA_SRC ORBSDK_MESA_BUILD ORBSDK_SDL2_SRC ORBSDK_SYSROOT

ok()  { printf '  ok       %s\n' "$*"; }
err() { printf '  FAILED   %s\n' "$*" >&2; RC=1; }
RC=0
TMPROOT="$(mktemp -d)"; trap 'rm -rf "$TMPROOT"' EXIT

rget()  { sed -n "s/[[:space:]]*#.*//; s/^$2:[[:space:]]*//p" "$1" | sed '/^[[:space:]]*$/d' | head -1; }
rlist() { sed -n "s/^$2:[[:space:]]*//p" "$1" | sed 's/[[:space:]]#.*//; /^[[:space:]]*$/d'; }
recipe() { local f="$REG/$1.recipe"; [[ -f $f ]] || { echo "no recipe ports/libraries/$1.recipe" >&2; exit 2; }; printf '%s\n' "$f"; }
# A recipe with a targets: line is only for those consoles.
for_target() { local t; t="$(rget "$REG/$1.recipe" targets)"; [[ -z $t || " $t " == *" ${ORBSDK_TARGET} "* ]]; }
names() { local n; while read -r n; do if for_target "$n"; then printf '%s\n' "$n"; fi; done < <((cd "$REG" && ls ./*.recipe 2>/dev/null | sed 's|^\./||; s|\.recipe$||') | LC_ALL=C sort); }
# What the sources of a recipe are at, for the stamp: a commit, and "-changed" when the checkout has changes.
source_state() {
  local f="$1" src owner
  owner="$(rget "$f" built-by)"; [[ -z $owner ]] || f="$REG/$owner.recipe"
  [[ -n $(rget "$f" pin) ]] || { rget "$f" version; return; }
  src="$(eval "printf '%s' \"$(rget "$f" source)\"")"
  printf '%s%s\n' "$(git -C "$src" rev-parse HEAD)" "$([[ -z $(git -C "$src" status --porcelain --untracked-files=no) ]] || echo -changed)"
}
abi() {
  [[ -s ${ORBSDK_SYSROOT}/.orbsdk-abi ]] || { echo "no sysroot ABI stamp; run scripts/build-sdk.sh" >&2; exit 4; }
  cat "${ORBSDK_SYSROOT}/.orbsdk-abi"
}

cmd_list() {
  printf '%-12s %-14s %s\n' PORTLIB VERSION UPSTREAM
  local n; while read -r n; do printf '%-12s %-14s %s\n' "$n" "$(rget "$REG/$n.recipe" version)" "$(rget "$REG/$n.recipe" upstream)"; done < <(names)
}

cmd_show() {
  local f; f="$(recipe "$1")" || exit 2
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
  f="$(recipe "$name")" || exit 2
  for_target "$name" || { err "$name is not built for ${ORBSDK_TARGET}"; return 1; }
  owner="$(rget "$f" built-by)"
  if [[ -n $owner ]]; then build_one "$owner" || return 1; BUILT+="$name "; return 0; fi
  local deps; deps="$(rlist "$f" depends; rlist "$f" "depends-${ORBSDK_TARGET}")"
  for dep in $deps; do build_one "$dep" || return 1; done
  printf '== build %s\n' "$name"
  # The build directory records its sysroot itself, so it is right after a build that failed as well. doc-13.
  local bdir; bdir="$(rget "$f" build-dir)"
  [[ -n $bdir ]] || { err "$name: the recipe has no build-dir:"; return 1; }
  orbsdk_fresh_build_dir "$(eval "printf '%s' \"$bdir\"")" || exit 4
  # Dropped BEFORE the build, so a build that fails partway cannot leave the previous stamp behind
  # looking like a current one. It is rewritten only after every recipe line has succeeded.
  rm -f "$STAMPS/$name.abi"
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    printf '   %s\n' "$line"
    # cmake/orbsdk.cmake refuses portlibs of another sysroot, and that is what these are until they are rebuilt.
    ORBSDK_PORTLIBS_UNCHECKED=1 bash -c "set -euo pipefail; $line" </dev/null || { err "$name: $line"; return 1; }
  done < <(rlist "$f" build)
  # A .pc file finds the prefix from its own place, because an installed SDK is somewhere else.
  local pc; for pc in "$PREFIX"/lib/pkgconfig/*.pc; do
    [[ -e $pc ]] && grep -qF "$PREFIX" "$pc" || continue
    sed -e 's|^prefix=.*|prefix=${pcfiledir}/../..|' -e "s|${PREFIX}|\${prefix}|g" "$pc" > "$pc.part" && mv "$pc.part" "$pc"
  done
  mkdir -p "$STAMPS"
  local n; while read -r n; do
    if [[ $n == "$name" || $(rget "$REG/$n.recipe" built-by) == "$name" ]]; then
      { abi; echo "target: ${ORBSDK_TARGET}"; echo "source: $(source_state "$REG/$n.recipe")"; } > "$STAMPS/$n.abi"; ok "$n stamped with sysroot ABI $(abi)"; BUILT+="$n "
    fi
  done < <(names)
}

cmd_build() {
  mkdir -p "$PREFIX"
  if [[ $1 == --all ]]; then
    # Into an empty prefix, so that no file of an earlier version stays in it.
    rm -rf "${PREFIX:?}"/{bin,include,lib,share}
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
  local vars=(); while IFS= read -r v; do vars+=("$v"); done < <(rlist "$f" resolves)
  (( ${#vars[@]} )) || return 0
  d="$TMPROOT/resolve.$name"; mkdir -p "$d"
  { echo 'cmake_minimum_required(VERSION 3.16)'; echo 'project(orbsdk_portlib_resolve C)'
    echo "find_package($pkg CONFIG REQUIRED)"
    for v in "${vars[@]}"; do echo "message(STATUS \"portlib-resolve: $v=\${$v}\")"; done; } > "$d/CMakeLists.txt"
  if ! cmake -G Ninja -S "$d" -B "$d/b" -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" </dev/null >"$d/log" 2>&1; then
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
  local name="$1" f p n=0 missing=0 want got vf src pin stamp tgt
  f="$(recipe "$name")" || exit 2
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
  [[ ${tgt} == "${ORBSDK_TARGET}" ]] || err "$name: built for ${tgt:-an unknown target}, and the target is ${ORBSDK_TARGET}"
  check_resolves "$name" "$f"
  # During work on a fork its checkout is ahead of the pin, so only --pinned makes this a failure.
  local owner; owner="$(rget "$f" built-by)"
  if [[ -n $owner ]]; then pin="$(rget "$REG/$owner.recipe" pin)"; else pin="$(rget "$f" pin)"; fi
  src="$(sed -n 's/^source: //p' "$STAMPS/$name.abi" 2>/dev/null || true)"
  if [[ -n $pin && $src != "$pin" ]]; then
    if (( PINNED )); then err "$name: built from ${src:-an unknown commit}, the recipe pins $pin"
    else printf '  note     %s: built from %s, the recipe pins %s\n' "$name" "${src:-an unknown commit}" "${pin:0:12}"; fi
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

# No file may be in both the sysroot and the prefix: the compiler would silently take the sysroot's. Compared by path,
# whatever library it belongs to. decision-26.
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

PINNED=0
if [[ ${1:-} == check && ${3:-} == --pinned ]]; then PINNED=1; set -- "$1" "$2"; fi
case "${1:-}" in
  list)  cmd_list ;;
  show)  [[ $# -eq 2 ]] || exit 2; cmd_show "$2" ;;
  build) [[ $# -eq 2 ]] || exit 2; cmd_build "$2" ;;
  check) [[ $# -eq 2 ]] || exit 2; cmd_check "$2" ;;
  *)     orbsdk_usage "$0"; exit 2 ;;
esac

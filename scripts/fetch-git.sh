# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Sourced by fetch-freebsd.sh and fetch-orbabi.sh, after env.sh: a sparse checkout of the commit in a lock file, with only
# the paths that the file lists.
#
#   fetch_git <name> <lock file> <directory> [--check|--print-root]

fetch_git() {
  local name="$1" lock="$2" dir="$3" mode="${4:-}" commit url p rc=0 paths=()
  case "${mode}" in
    ''|--check) ;;
    --print-root) printf '%s\n' "${dir}"; return 0 ;;
    -h|--help) orbsdk_usage "$0"; return 0 ;;
    *) orbsdk_usage "$0" >&2; return 2 ;;
  esac
  commit="$(awk -F': *' '/^commit:/{print $2; exit}' "${ORBSDK_ROOT}/${lock}")"
  url="$(awk '/^source:/{sub(/^source:[[:space:]]*/, ""); print; exit}' "${ORBSDK_ROOT}/${lock}")"
  while IFS= read -r p; do paths+=("${p}"); done < <(awk -F': *' '/^path:/{print $2}' "${ORBSDK_ROOT}/${lock}")
  [[ ${#commit} -eq 40 && -n ${url} && ${#paths[@]} -gt 0 ]] || { printf 'FAILED  %s is incomplete\n' "${lock}" >&2; return 1; }

  _fetch_git_state || rc=$?
  if [[ ${mode} == --check ]]; then
    (( rc != 1 )) || return 1
    (( rc == 0 )) || { printf 'INCOMPLETE  no pinned %s at %s; run %s\n' "${name}" "${dir}" "scripts/$(basename "$0")" >&2; return 4; }
  elif (( rc == 1 )); then return 1
  else
    if (( rc == 2 )); then
      rm -rf "${dir:?}"; mkdir -p "${dir}"
      git -C "${dir}" init -q
      git -C "${dir}" remote add origin "${url}"
      git -C "${dir}" config core.sparseCheckout true
    fi
    if (( rc != 0 )); then git -C "${dir}" sparse-checkout set --no-cone "${paths[@]}"; fi
    if (( rc == 2 )); then
      git -C "${dir}" fetch -q --depth 1 --filter=blob:none origin "${commit}" &&
      git -C "${dir}" -c advice.detachedHead=false checkout -q "${commit}" || { printf 'FAILED  cannot fetch %s from %s\n' "${commit}" "${url}" >&2; return 1; }
    fi
    _fetch_git_state || { printf 'FAILED  %s does not match %s\n' "${dir}" "${lock}" >&2; return 1; }
  fi
  printf 'ok       %s %s at %s\n' "${name}" "${commit:0:12}" "${dir}"
}

# With fetch_git's variables: 0 as the lock file says, 1 not to be touched, 2 absent, 3 other paths
_fetch_git_state() {
  local head
  [[ -d ${dir}/.git ]] && head="$(git -C "${dir}" rev-parse HEAD 2>/dev/null)" || return 2
  [[ ${head} == "${commit}" ]] || { printf 'FAILED  %s is at %s, not the pinned %s\n' "${dir}" "${head}" "${commit}" >&2; return 1; }
  [[ -z $(git -C "${dir}" status --porcelain) ]] || { printf 'FAILED  %s has local changes; it is read-only\n' "${dir}" >&2; return 1; }
  [[ $(printf '%s\n' "${paths[@]}") == "$(git -C "${dir}" sparse-checkout list)" ]] || return 3
}

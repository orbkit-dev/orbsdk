#!/usr/bin/env bash
# Copyright (c) 2027 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Install orbsdk, the SDK for the PlayStation 4 and the PlayStation 5, with one command. See doc-55.
#
#   curl -fsSL https://raw.githubusercontent.com/orbkit-dev/orbsdk/main/get.sh | bash
#   curl -fsSL ... | bash -s -- --version 1.0.0
#
#   --version <version>   default: the newest release
#   --to <directory>      default: ~/.orbsdk; the SDK is in <directory>/<version>
#   --no-path             do not add the SDK to PATH in the shell's start file
#   --archive <file>      install this archive instead of a download
#
# Exit codes: 0 ok · 1 failed · 2 usage · 4 a program is missing, or there is no archive for this computer
set -euo pipefail

main() {
  local version='' to="${HOME}/.orbsdk" path=1 archive='' host missing='' t
  local releases="${ORBSDK_RELEASES:-https://github.com/orbkit-dev/orbsdk/releases/download}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --version|--to|--archive) [[ -n ${2:-} ]] || usage "$1 needs a value" ;;
    esac
    case "$1" in
      --version) version="${2#v}"; shift 2 ;;
      --to) to="$2"; shift 2 ;;
      --archive) archive="$2"; shift 2 ;;
      --no-path) path=0; shift ;;
      *) usage "unknown option $1" ;;
    esac
  done
  case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) host=macos-arm64 ;;
    Linux/x86_64) host=linux-x64 ;;
    Linux/aarch64|Linux/arm64) host=linux-arm64 ;;
    *) incomplete "there is no archive for $(uname -sm)" ;;
  esac
  for t in curl tar zstd xz cmake ninja python3 glslangValidator; do
    # The tar of macOS reads xz itself.
    [[ ${t} == xz && ${host} == macos-* ]] || command -v "${t}" >/dev/null 2>&1 || missing+=" ${t}"
  done
  [[ -z ${missing} ]] || incomplete "missing:${missing}
            macOS          brew install cmake ninja glslang zstd
            Debian, Ubuntu sudo apt install cmake ninja-build python3 glslang-tools zstd curl xz-utils
            Fedora         sudo dnf install cmake ninja-build python3 glslang zstd curl xz tar"

  mkdir -p "${to}"; to="$(cd "${to}" && pwd)"
  PART="$(mktemp -d "${to}/.part.XXXXXX")"; trap 'rm -rf "${PART}"' EXIT
  if [[ -z ${archive} ]]; then
    [[ -n ${version} ]] || version="$(newest)"
    [[ ${version} =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9a-z.]+)?$ ]] || usage "a version is like 1.0.0 or 1.0.0-rc1, not '${version}'"
    [[ ! -e ${to}/${version} ]] || die "${to}/${version} exists; remove it to install ${version} again"
    local name="orbsdk-${version}-${host}.tar.zst"
    archive="${PART}/${name}"
    printf 'download %s\n' "${name}"
    curl --fail --silent --show-error --location --retry 3 -o "${PART}/SHA256SUMS" "${releases}/v${version}/SHA256SUMS" \
      || die "there is no release ${version}"
    curl --fail --silent --show-error --location --retry 3 -o "${archive}" "${releases}/v${version}/${name}" || die "the download of ${name} failed"
    local sum; sum="$(awk -v n="${name}" '$2 == n || $2 == "*" n {print $1}' "${PART}/SHA256SUMS")"
    [[ -n ${sum} && $(sha256 "${archive}") == "${sum}" ]] || die "${name} does not match SHA256SUMS"
  fi
  [[ -f ${archive} ]] || die "no ${archive}"
  mkdir "${PART}/new"
  zstd -dc "${archive}" | tar -xf - -C "${PART}/new" --strip-components=1 || die "could not unpack ${archive}"
  version="$(cat "${PART}/new/share/orbsdk/VERSION")" || die "${archive} is not an archive of orbsdk"
  [[ ! -e ${to}/${version} ]] || die "${to}/${version} exists; remove it to install ${version} again"
  "${PART}/new/install.sh" >"${PART}/log" 2>&1 || { cat "${PART}/log" >&2; die "install.sh failed"; }
  mv "${PART}/new" "${to}/${version}"
  ln -sfn "${version}" "${to}/current"
  printf 'ok       orbsdk %s is in %s\n' "${version}" "${to}/${version}"

  local line="export PATH=\"${to}/current/bin:${to}/current/prospero/bin:\$PATH\"" rc
  case "${SHELL:-}" in */zsh) rc="${ZDOTDIR:-${HOME}}/.zshrc" ;; *) rc="${HOME}/.bashrc" ;; esac
  if [[ ${path} -eq 0 ]]; then :
  elif grep -qsF "${line}" "${rc}"; then printf 'ok       %s has it on PATH already\n' "${rc}"
  else
    printf '\n# orbsdk\n%s\n' "${line}" >> "${rc}"
    printf 'ok       added to PATH in %s; open a new terminal\n' "${rc}"
  fi
  printf '         start a project: orbis-new mygame\n'
}

usage() { printf 'USAGE  %s\n       get.sh [--version <version>] [--to <directory>] [--no-path] [--archive <file>]\n' "$1" >&2; exit 2; }
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
incomplete() { printf 'INCOMPLETE  %s\n' "$*" >&2; exit 4; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
# A release candidate counts only while there is no full release.
newest() {
  local api=https://api.github.com/repos/orbkit-dev/orbsdk/releases tag
  tag="$(curl -fsSL "${api}/latest" 2>/dev/null | sed -n 's/^ *"tag_name": *"v\([^"]*\)".*/\1/p' | head -1)" || true
  [[ -n ${tag} ]] || tag="$(curl -fsSL "${api}?per_page=1" 2>/dev/null | sed -n 's/^ *"tag_name": *"v\([^"]*\)".*/\1/p' | head -1)" || true
  [[ -n ${tag} ]] || die "could not find the newest release; name one with --version"
  printf '%s\n' "${tag}"
}
# In a function, so that a download that breaks off runs nothing.
main "$@"

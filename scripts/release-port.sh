#!/usr/bin/env bash
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Make the files of a port's release: the package for the PlayStation 4, the .zip for the PlayStation 5, the sources, the
# checksums and the notes. It publishes nothing. doc-56.
#
#   scripts/release-port.sh <program> --version 01.00 [--out <dir>] [--jobs N] [--allow-dirty]
#
# --allow-dirty is for a trial: the notes of a release name a commit, so the checkout has to be one.
# Exit codes are the interface:  0 ok  ·  1 failed  ·  2 usage  ·  4 incomplete
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
die() { printf 'FAILED  %s\n' "$*" >&2; exit 1; }
usage() { sed -n '8p' "$0" >&2; exit 2; }

[[ $# -ge 1 && $1 != -* ]] || usage
PROGRAM="$1"; shift
VERSION=""; OUT=""; JOBS=(); DIRTY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) shift; VERSION="${1:?--version needs a value}" ;;
    --out)     shift; OUT="${1:?--out needs a directory}" ;;
    --jobs)    shift; JOBS=(--jobs "${1:?--jobs needs a number}") ;;
    --allow-dirty) DIRTY=1 ;;
    *) usage ;;
  esac
  shift
done
PORT="${ORBSDK_ROOT}/ports/${PROGRAM}"
[[ ${PROGRAM} =~ ^[a-z0-9]+$ && -x ${PORT}/build.sh ]] || { printf 'no ports/%s/build.sh\n' "${PROGRAM}" >&2; exit 2; }
[[ ${VERSION} =~ ^[0-9]{2}\.[0-9]{2}$ ]] || { printf -- '--version must look like 01.00\n' >&2; exit 2; }
# A port that does not pass the version on would have 01.00 in its package for ever, and no console would see an update.
grep -q APP_VERSION "${PORT}/build.sh" || die "ports/${PROGRAM}/build.sh does not use APP_VERSION"
COMMIT="$(git -C "${ORBSDK_ROOT}" rev-parse HEAD)"
[[ -z $(git -C "${ORBSDK_ROOT}" status --porcelain) ]] || (( DIRTY )) || die "the checkout has changes that no commit has"

NAME="${PROGRAM}-${VERSION}"
OUT="${OUT:-${ORBSDK_WORK}/release/${NAME}}"
[[ ! -e ${OUT} ]] || die "${OUT} exists; remove it or name another directory with --out"
SRC="$("${ORBSDK_ROOT}/scripts/port-source.sh" "${PROGRAM}")" || exit $?
mkdir -p "${OUT}"

# Each build prints "ok  <path>" last: the package, or the folder of the title.
build() {
  local log="${OUT}/.$1.log" rc=0
  ORBSDK_TARGET="$1" APP_VERSION="${VERSION}" "${PORT}/build.sh" ${JOBS[@]+"${JOBS[@]}"} > "${log}" 2>&1 || rc=$?
  (( rc == 0 )) || { cat "${log}" >&2; return "${rc}"; }
  sed -n 's/^ok  *//p' "${log}" | tail -1
}
PKG="$(build orbis)" || exit $?
APP="$(build prospero)" || exit $?
[[ -s ${PKG} && -s ${APP}/eboot.bin ]] || die "a build gave no package"
rm -f "${OUT}"/.*.log
cp "${PKG}" "${OUT}/${NAME}-ps4.pkg"

python3 - "${APP}" "${OUT}" "${NAME}" "${VERSION}" "${SRC}" <<'PY'
import gzip, json, os, sys, tarfile, zipfile
app, out, name, version, src = sys.argv[1:]
title_id = os.path.basename(app)
with open(f"{app}/sce_sys/param.json", encoding="utf-8") as f:
    param = json.load(f)
want = "{}.0{}.000".format(*version.split("."))
if (param["titleId"], param["contentVersion"]) != (title_id, want):
    sys.exit(f"FAILED  param.json has {param['titleId']} {param['contentVersion']}, not {title_id} {want}")

def files(root, skip=()):
    for d, dirs, names in os.walk(root):
        dirs[:] = sorted(x for x in dirs if x not in skip)
        for n in sorted(names):
            if n != ".DS_Store":
                yield os.path.join(d, n)

# The title's folder at the top, which is what the stores of the PlayStation 5 take. Fixed times: the same build, the same file.
with zipfile.ZipFile(f"{out}/{name}-ps5.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for p in files(app):
        i = zipfile.ZipInfo(f"{title_id}/{os.path.relpath(p, app)}", (2027, 1, 1, 0, 0, 0))
        i.compress_type, i.external_attr = zipfile.ZIP_DEFLATED, 0o100644 << 16
        with open(p, "rb") as f:
            z.writestr(i, f.read())

def plain(t):
    t.mtime, t.uid, t.gid, t.uname, t.gname = 0, 0, 0, "", ""
    return t
with open(f"{out}/{name}-source.tar.gz", "wb") as raw, gzip.GzipFile("", "wb", 9, raw, 0) as gz, \
        tarfile.open(fileobj=gz, mode="w") as t:
    for p in files(src, (".git",)):
        t.add(p, f"{name}-source/{os.path.relpath(p, src)}", recursive=False, filter=plain)
PY

UP="$(grep -l '^into:[[:space:]]*\.$' "${PORT}"/patches/*/SERIES | head -1)"
field() { sed -n "s/^$1:[[:space:]]*//p" "${UP}" | head -1; }
cat > "${OUT}/notes.md" <<EOF
| file | for |
|---|---|
| \`${NAME}-ps4.pkg\` | PlayStation 4: install the package |
| \`${NAME}-ps5.zip\` | PlayStation 5: unpack it and copy the folder \`$(basename "${APP}")\` to \`/data/homebrew\` |
| \`${NAME}-source.tar.gz\` | the sources that it was built from, with our patches |

Built from [upstream's $(field ref | cut -c1-10)]($(field upstream | sed 's/\.git$//')/tree/$(field ref)) with
[orbsdk $(cut -c1-40 "${ORBSDK_ROOT}/VERSION")](https://github.com/orbkit-dev/orbsdk/tree/${COMMIT}/ports/${PROGRAM}).
EOF
(cd "${OUT}" && { command -v sha256sum >/dev/null && sha256sum "${NAME}"-* || shasum -a 256 "${NAME}"-*; } > SHA256SUMS)
printf 'ok       %s\n' "${OUT}"

---
id: doc-56
title: 'Releasing a port: the files and the workflow'
type: guide
created_date: '2027-01-01'
---
**Status: tried with OpenTyrian and the public SDK 1.0.0-rc1, on a Mac and in a clean Ubuntu 24.04 (ARM64). Nothing is published yet.**

`scripts/release-port.sh <program> --version 01.00` makes the files of a release and publishes nothing. It works in a checkout with its
own SDK, and with an installed one that `ORBIS_SDK` names.

| file | what |
|---|---|
| `<program>-<version>-ps4.pkg` | the package for the PlayStation 4 |
| `<program>-<version>-ps5.zip` | the title's folder at the top, as ProsperoStore wants it |
| `<program>-<version>-source.tar.gz` | upstream's sources with our patches applied, for licences such as the GPL |
| `SHA256SUMS`, `notes.md` | the checksums, and the text of the release with both commits |

On one host system the `.zip` and the sources are the same bytes in each build, also from another directory. The `.pkg` is not. A Mac
and Linux make an `eboot.bin` that differs by some bytes, so the sums of a release are those of its workflow.

## The version

It is `00.00`, the form of the PlayStation 4's `APP_VER`. The PlayStation 5's `contentVersion` is made from it: 01.02 gives
`01.002.000`. **Raise it in every release**: a console sees an update only when the number is higher. The tag is `v` and the version.

## What a port needs for it

- `build.sh` passes `APP_VERSION` on to the package. The script refuses a port that does not.
- The licence texts are in the package, in `licenses/`. `scripts/port-licenses.sh` collects the program's own, those of the C library,
  and those of the portlibs that `build.sh` names.
- `build.sh` prints `ok  <path>` last, with the package or the title's folder.

OpenTyrian has all three. The other ports get them before their first release.

## On GitHub

`.github/workflows/port.yml` of `orbkit-ports/.github` does the work for every port: it installs the SDK with our action, runs the script
and keeps the files. The repository of a port calls it with three values: the program, the version of the SDK, and the commit of orbsdk.
A tag `v01.00` also makes a draft of the release.

1. Raise the two pins in the port's `release.yml`, if the release needs it, and commit.
2. Push the tag.
3. Install both files of the draft on the consoles and play.
4. Add what has changed for a player to the notes, and publish the draft.

A tag whose draft is not good is not used again after publishing: a store that has the file would see another one under its name.

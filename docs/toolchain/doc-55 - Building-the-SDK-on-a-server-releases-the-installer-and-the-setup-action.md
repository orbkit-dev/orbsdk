---
id: doc-55
title: 'Building the SDK on a server, releases, the installer and the setup action'
type: guide
created_date: '2027-01-01'
---
**Status: release 1.0.0-rc1 was built by it on 2027-01-01, for all three hosts, with the install tests passed.**

| file | what |
|---|---|
| `ci/build.sh` | the whole build from a checkout and nothing else: fetch the pins, build for both consoles, run `tests/run.sh` and `tests/sdk/check.sh`. It runs on any computer |
| `.github/workflows/sdk.yml` | runs that script for the three hosts and keeps the archives; then installs each on a fresh runner with the action and builds a project of each type |
| `get.sh` | the installer, for `curl ... \| bash`: downloads the archive of a release, checks it, runs its `install.sh` |
| `action.yml` | `uses: orbkit-dev/orbsdk@v<version>` in another repository: installs the SDK and puts its programs on `PATH` |

The scripts are the source of truth, and the workflow only calls them. On Linux it runs in the image of `ci/linux/Dockerfile`, so a
failure can be repeated on a computer with Docker.

## When it runs

- A push to `main`, for all three hosts, unless it changes only `docs/`, `assets/` or Markdown files. A newer push stops the build of an
  older one.
- A tag `v<version>`, which also makes the draft of a release.
- By hand, for one host or for all.

These runners cost nothing for a public repository. For a private one of an organization on the free plan, GitHub's prices on 2027-01-01
were 0.006 USD a minute on Linux x86-64, 0.005 on Linux ARM64 and 0.062 on macOS, out of 12 USD a month.

A private repository's runner has 2 or 3 processors, 7 or 8 GB of memory and 14 GB of disk.

A build from nothing in the Linux image (ARM64, 4 processors of an M-series Mac) took 17 minutes and 14.4 GB: 7.5 for the checkouts,
LLVM and the builds, 6.9 for nix. So the workflow removes the Android SDK from the runner first. That is enough: the first
run there, for Linux x86-64 with 2 processors, took 34 minutes, 19 of them for the libraries.

## Nix in the Linux image is its own release, not Ubuntu's

Ubuntu 24.04 has nix 2.18.1. On 2027-01-01 it began to end with a segmentation fault on GitHub's runners, x86-64 and ARM64, in every
one of ten calls, within a fifth of a second and without a message. Five hours earlier the same image had built there. Its packages
had not changed, and the same image works in Docker on a Mac. **The cause is not known.** The workflow's token did not help, so it is
not only GitHub's limit for requests without one.

The same nix has a defect that can be repeated: it aborts when it tries a download again after a compressed error answer (429, 500
or 503 with gzip, from a local server).

So `ci/linux/Dockerfile` installs nix 2.36.1 from nixos.org, pinned by its hash: the version that the action installs on macOS, where
no build failed. `ci/build.sh` fetches nix's tools first, in up to three tries, so that a failure stops a build in its first minutes.
Nix gets the workflow's token on both systems.

GitHub starts a workflow by hand only when its file is on the default branch.

## LLVM: only what is used

The official archive of LLVM unpacks to 7.3 GB on macOS and 12 GB on Linux, most of it MLIR, LLDB, clang-tidy and LLVM's own
libraries. `keep` in `llvm.lock` names what `scripts/fetch-llvm.sh` and the SDK's `install.sh` unpack: 0.6 GB. Checked on macOS: both
sysroots built with it have the same ABI stamp as with the whole LLVM, and `tests/sdk/check.sh` passes. An installed SDK has 1 GB.

The sources are treated the same way: 0.2 GB of 2.4, with the same sysroot.

A program that is missing is added to `keep`. `clang-scan-deps` is there because CMake calls it for C++20 with Ninja.

## Using the action

```yaml
- uses: actions/checkout@v7
- uses: orbkit-dev/orbsdk@v1.0.0
  with:
    version: 1.0.0   # the newest release without it
- run: ./build.sh ps4 && ./build.sh ps5
```

It runs `get.sh`, which downloads the archive and `SHA256SUMS` from the release `v<version>` and refuses a file that does not match. With
`archive` it takes a file instead, which is how the workflow tries an archive that is not released.

## Making a release

1. Put the version in `VERSION`, for example `1.0.0-rc1`, and merge it to `main`.
2. Push the tag `v<version>`. The workflow builds and tries all three archives, and then makes a **draft** of the release with them and
   `SHA256SUMS`. A version with a `-` becomes a pre-release. It stops if the tag and `VERSION` differ.
3. Read the draft and publish it. Nobody but the maintainers sees it before that.

`get.sh` without a version takes the newest full release, and a release candidate only while there is no full one.

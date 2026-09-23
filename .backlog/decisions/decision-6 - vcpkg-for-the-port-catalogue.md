---
id: decision-6
title: vcpkg for the port catalogue
date: '2026-09-20 21:12'
status: accepted
---

## Context

The current portlib registry refuses, by design, to be a package manager: "It builds nothing, fetches
nothing and installs nothing." There is no `depends:` key in any recipe, no lockfile, no solver and no
transitive closure. The commands that produce a portlib live in prose; installation is a hand-typed
`cmake --install`. Three libraries are tracked this way.

That refusal was coherent while the registry's job was only to let a stranger tell what a prefix
contains. It is also the reason port count does not scale.

The alternatives, honestly: pacman/PKGBUILD is the scene's lingua franca (devkitPro, VitaSDK's 2026
rewrite, `ps5-payload-dev/pacbrew-repo` with 170 recipes), and its cost is that we would build, sign,
host and write every recipe ourselves. Conan 2 is equally capable and cleaner about build/host
profiles, but Conan Center recipes branch on `self.settings.os` and reject unknown values, so a custom
`os: Orbis` means touching recipes. Nix would give reproducibility and a cache for free, but a new
platform in the cross stdenv is the highest-skill path, third parties would need Nix, and devkitNix
itself gave up and unpacks Docker images.

vcpkg supplies roughly 2500 portfiles that already cross-compile through
`VCPKG_CHAINLOAD_TOOLCHAIN_FILE`, generate meson cross files, pass `--host` to autotools, support
overlay ports for the ones needing a patch, and read from an HTTP binary cache. Against a faithful
FreeBSD x86_64 target, most portfiles will not know they are on a console. Xbox shows the entry cost:
the triplet is four lines.

## Decision

vcpkg, with a four-line `x64-orbis` triplet that chainloads our toolchain file, and overlay ports only
where a patch is genuinely needed.

Binary cache: a read-only HTTP provider against a bucket we already run.

## Consequences

⚠ **Not executed yet.** ORB-14 (the triplet and the first overlay ports) is open, and it was deliberately
held until gate G2 resolved, because a binary cache built against an unsettled C ABI is worse than none
([[decision-22]]). Until then the recipes and `tools/orbis-portlib.sh` are the catalogue, rebuilt inside
orbsdk by ORB-46 and load-bearing for the sysroot ABI stamp ([[decision-17]]).

- The `.recipe` files and `orbis-portlib.sh` are retired **when this lands**, not before. The knowledge
  in them is not lost: the `upstream:` versus `fork:` distinction, `exit:` routes and `upstream-status:`
  map one-to-one onto an overlay port directory, and the weekly dry-apply job keeps running against the
  patches there.
- Microsoft CI-test nothing on the Xbox triplet and roughly 1100 ports fail there. The answer is not
  to chase 2500 ports but to build a curated list nightly from an empty cache, so rot is found by a
  job rather than by a user mid-port (ORB-23).
- Nix stays useful for our own dev shells. It does not become the contract.
- **What would reverse this**: wanting to share recipes with `ps5-payload-dev`, whose model installs
  packages onto the console — an app-store use vcpkg does not serve — or deciding that a console-side
  package repository is part of the product. Then `pacbrew`'s shape with `arch=('orbis')` is the
  sibling to join.

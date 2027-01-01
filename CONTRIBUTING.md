# Contributing

orbsdk has one maintainer and is in active development. Bug reports, results from other consoles and small fixes are welcome. For a larger
change, ask first.

Issues and questions for all of OrbKit are in one place, the repository [community](https://github.com/orbkit-dev/community), and not here.

## Reporting a problem

Open [an issue in the community repository](https://github.com/orbkit-dev/community/issues). Say which version of the SDK you have (`share/orbsdk/VERSION`), on which computer, and for which console and firmware. For a program that
fails on the console, add the part of the kernel log from its start to its end;
[this document](docs/console/doc-4%20-%20Working-with-the-console-deploy-logs-and-reading-klog.md) says how to read it. Remove what
identifies your console or account: user ids, addresses, account names.

## Changing something

- Build the SDK as the [README](README.md#building-the-sdk) says, and run `tests/run.sh` and `tests/sdk/check.sh`. Neither needs a console.
- [CLAUDE.md](CLAUDE.md) has the working rules, for people and agents alike: where documents go, how a decision is recorded, commit messages.
- Work on a branch. It lands on `main` as one commit.

## What we cannot take

- Files of Sony's: modules, firmware, keys, headers or documentation of the official SDK, or code written from them.
- Code under a licence that does not fit. Ours are in [LICENSE](LICENSE) and [LICENSE.MIT](LICENSE.MIT). Say where code comes from if you
  did not write it.
- Data of a game, and anything whose purpose is to run copies that the user does not own.

---
id: decision-39
title: One repository with releases for each port
date: '2027-01-01'
status: accepted
---
## Context

The ports are built from `ports/<program>/` of this repository (decision-35). Their packages need a place where players and the
homebrew stores find them. The stores set the rules, read on 2027-01-01:

- ProsperoStore (PlayStation 5) takes a `.zip` from a release on GitHub. The release's tag is the version, and the licence has to
  be the one that GitHub detects in that repository.
- Another store reads only the newest release of each repository.

## Decision

The organization `orbkit-ports` has one public repository for each port. It contains a README, the program's licence and a workflow,
and its releases have the packages for both consoles. Build scripts and patches stay here. doc-56 says how a release is made.

The alternative was one repository with all packages. It is less to look after, but it has one licence, one newest release and one
series of tags, so neither store could list two ports from it.

## Consequences

- Each port has its own version, and a release of one does not touch the others.
- Each port costs a repository that somebody keeps in order. The common part, the workflow, is once in `orbkit-ports/.github`.
- **A port's repository names a commit of orbsdk and a version of the SDK.** Nothing moves them by itself: a change here reaches
  players when a person raises them and makes a release.
- Issues are off there too; they go to `orbkit-dev/community`.
- `orbis-ports`, where the forks were, is retired in the end.

## What would reverse it

Stores that take several programs from one repository, or so many ports that the repositories cost more than the stores give.

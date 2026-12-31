---
id: decision-11
title: 'Feature branches squashed to main, worktrees for parallel work'
date: '2026-09-20 21:12'
status: accepted
---

## Context

Working directly on `main` with an agent in the loop produces hundreds of commits a week, most of them
state churn rather than work: a status field flipped, an acceptance criterion ticked, an
implementation note appended. Git history then stops being a record of what changed and becomes a
transcript of a task tracker.

Two further facts make it worse here. `git bisect` is expensive in this organisation because a build
is Mesa or LLVM, so every no-op commit costs a real cycle. And most repositories in the org are forks
carrying upstream history — RetroArch has 227k commits — that are periodically rebased, where churn
costs again on every rebase.

## Decision

Work happens on feature branches. A branch lands on `main` as exactly one squashed commit, and only
when the work on it is finished. Never commit directly to `main`.

One branch = one task = one context window. If a branch will not fit in one context window, it is two
tasks.

For a second feature in parallel, open a `git worktree` rather than stashing or switching branches.
Each worktree is its own checkout with its own build directory, so two builds never fight over one
tree and neither loses state to a branch switch.

## Consequences

- Inside a branch, commit as often as is useful; only the squashed result becomes history.
- Task state transitions ride along with the commit that does the work. A commit whose only content is
  a status change does not exist.
- Task tracking for the product forks lives in the SDK repository, labelled, rather than in the forks
  themselves.
- `git log` stays readable without filters, and `git bisect` tests only commits that changed code.
- The cost is discipline at merge time and a little disk for worktrees. Both are cheap; the
  alternative is unreadable history that a stranger — or the maintainer in two years — cannot mine.
- **What would reverse this**: several people working on one feature at the same time, who need each other's commits before the
  feature is finished.

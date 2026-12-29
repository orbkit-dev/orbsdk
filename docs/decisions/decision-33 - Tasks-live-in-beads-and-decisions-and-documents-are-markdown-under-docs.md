---
id: decision-33
title: 'Tasks live in beads, and decisions and documents are markdown under docs/'
date: '2026-12-29'
status: accepted
---

## Context

decision-12 chose Backlog.md for tasks, documents and decisions, and kept the task state out of git
because it changes too often. The sibling repositories (orbatlas, x86jit) have since moved to beads, and
the PlayStation 5 work crosses between them and this one.

## Decision

Tasks are in beads, set up as orbatlas's: an embedded Dolt database in `.beads/`, with only its
configuration tracked. Milestones became epics. Every task kept its number: `ORB-79.2` is `orb-79.2`.

Decisions and documents stay committed markdown with the same ids, and moved from `.backlog/` to `docs/`.

The alternative was to stay on Backlog.md, which works and whose files anyone can read without a tool.

## Consequences

- Task state has a history and real dependencies (`bd ready`), and still makes no commits.
- The cost: task text is no longer a file. It needs `bd`, and `bd export` is the way out.
- The database is pushed to `origin` (`refs/dolt/data`), so every task is as public as the repository.
  It has to be reviewed, history included, before the repository is made public.
- Documents and decisions are created by hand. No tool assigns their numbers any more.

**What would reverse this:** beads failing to keep the data safe, or contributors needing to read tasks
without installing it.

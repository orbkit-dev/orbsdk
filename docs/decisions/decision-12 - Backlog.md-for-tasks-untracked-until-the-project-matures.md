---
id: decision-12
title: 'Backlog.md for tasks, untracked until the project matures'
date: '2026-09-20 21:12'
status: superseded
---

> **Superseded by decision-33** (2026-12-29): tasks are in beads. The churn argument below still holds and
> is one of the reasons.

## Context

The organisation needs somewhere to keep committed work that is not the maintainer's memory, and the
obvious heavy options are wrong at this size: Jira and Confluence are too much for one person, and
Confluence is not greppable from a terminal, which matters because the primary reader is an agent.

Backlog.md stores tasks, documents and decisions as plain Markdown inside the repository, searchable
with one command and usable by an agent through a CLI rather than a service. That matches the project
goal of being forkable: a tracker you can clone is a tracker that survives the maintainer.

⚠ **THE OPERATIVE REASON IS CHURN, AND THE FAILURE MODE IS SPECIFIC.** A task tracker inside git
generates a commit for every state change, and during heavy development the state moves constantly —
so what arrives is **a commit whose entire content is backlog task updates.** That is the thing being
prevented, and the maintainer named it in as many words on 2026-09-23. It is the same risk that
produced [[decision-11]].

The maturity wording — "task state is scaffolding while the project has no external users" — is close
but points at the wrong measure. ⚠ **The trigger is not maturity, a release, a closed gate or external
users. It is how much the task state is moving.** The intent is to track tasks once the main
development phase is over and there is less juggling; that is the maintainer's own formulation, and it
is a judgement about churn rather than about the project's standing. Both gates were closed and a core
was running on hardware while the churn was at its highest.

## Decision

Adopt Backlog.md for tasks, milestones and decisions, with `backlog_directory` set to `.backlog`.

Task state is **not tracked in git** for now: `.backlog/tasks/`, `drafts/`, `archive/`, `completed/`
and `milestones/` are ignored. Decisions, documents and `config.yml` **are** tracked, because an
untracked decision does not survive a lost laptop and cannot be read by anyone else — which is exactly
the risk this project is trying to reduce.

## Consequences

- `auto_commit` stays `false`. Nothing commits itself.
- **The ignore is temporary and lifts on the maintainer's call**, when the main development phase is
  over and the task state stops moving so much. It is not a permanent position, and nothing in this
  decision should be read as one. ⚠ Equally, a session should not propose lifting it while development
  is still churning — the call is the maintainer's, and the churn is the thing being judged.
- What would make it cheap to lift earlier: something that refuses a task-only commit by construction
  rather than by convention — a `pre-commit` hook rejecting a commit in which every changed path is
  under `.backlog/tasks/`. Then the tracking and the hygiene stop competing. Until then the ignore is
  the enforcement.
- **Where a measurement or a reason goes if it is worth keeping**, given that a task note is not: into
  a `backlog doc` or a decision, both tracked, or into the body of the commit that does the work. This
  project's commit bodies carry the reasoning for exactly this reason. A note in a task is the working
  record and being local is the point.
- The rule from [[decision-11]] still applies to what *is* tracked: the state transition rides with
  the commit that does the work, rather than arriving as a commit of its own.
- Because git cannot re-include a path under an ignored directory, the ignore list names the task
  subdirectories individually rather than ignoring `.backlog/` wholesale.
- Decisions are cited by id from code and from `plan.md`. `plan.md` keeps the narrative and the
  phases; it stops being the home of the decision text.
- Reversing this means exporting Markdown files, which is the cheapest exit any tracker offers. That
  cheap exit is most of the reason for choosing it.

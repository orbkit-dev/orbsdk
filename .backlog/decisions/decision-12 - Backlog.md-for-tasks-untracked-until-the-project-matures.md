---
id: decision-12
title: 'Backlog.md for tasks, untracked until the project matures'
date: '2026-09-20 21:12'
status: accepted
---

## Context

The organisation needs somewhere to keep committed work that is not the maintainer's memory, and the
obvious heavy options are wrong at this size: Jira and Confluence are too much for one person, and
Confluence is not greppable from a terminal, which matters because the primary reader is an agent.

Backlog.md stores tasks, documents and decisions as plain Markdown inside the repository, searchable
with one command and usable by an agent through a CLI rather than a service. That matches the project
goal of being forkable: a tracker you can clone is a tracker that survives the maintainer.

The risk is the same one that produced [[decision-11]]: a task tracker inside git generates commits
for every state change.

There is also a maturity argument. Task state is scaffolding while the project has no external users,
and a history of scaffolding is not worth carrying forever.

## Decision

Adopt Backlog.md for tasks, milestones and decisions, with `backlog_directory` set to `.backlog`.

Task state is **not tracked in git** for now: `.backlog/tasks/`, `drafts/`, `archive/`, `completed/`
and `milestones/` are ignored. Decisions, documents and `config.yml` **are** tracked, because an
untracked decision does not survive a lost laptop and cannot be read by anyone else — which is exactly
the risk this project is trying to reduce.

## Consequences

- `auto_commit` stays `false`. Nothing commits itself.
- When the project reaches enough maturity to be worth the history, task state starts being tracked,
  and the rule from [[decision-11]] applies: the state transition rides with the commit that does the
  work.
- Because git cannot re-include a path under an ignored directory, the ignore list names the task
  subdirectories individually rather than ignoring `.backlog/` wholesale.
- Decisions are cited by id from code and from `plan.md`. `plan.md` keeps the narrative and the
  phases; it stops being the home of the decision text.
- Reversing this means exporting Markdown files, which is the cheapest exit any tracker offers. That
  cheap exit is most of the reason for choosing it.

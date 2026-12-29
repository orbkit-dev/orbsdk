---
id: doc-23
title: The documentation layout as it stands
type: guide
created_date: '2026-09-23 10:49'
---


The rules are in `CLAUDE.md` under "Where a document goes". This is the tree they produce and the
measurement that made it cheap to change.

## The tree, 2026-09-23, with `console/` added on 2026-12-29

```
docs/
  console/     doc-4, doc-29                           working with the PS4 and the PS5
  abi/         doc-2, doc-5, doc-7, doc-8              what the kernel's boundary looks like
  runtime/     doc-1, doc-6, doc-11, doc-19, doc-20, doc-21, doc-33    orbsdk's own runtime code
  ports/       doc-13, doc-14                          third-party source and the patches on it
  toolchain/   doc-3, doc-9, doc-10, doc-12, doc-15 .. doc-18, doc-22, doc-23, doc-30 .. doc-32   how a program is built
```

`ports/` holds two documents rather than three deliberately: the rule is no directory for a *single*
document, and third-party source plus the patches on it is one subject — the fastest-growing one, since
ORB-60 added ten patches over nine cores in a day.

`docs/` also holds `decisions/`, `drafts/` and two dated documents from 2026-09-20,
the founding architecture review and the survey of the predecessor: no ids,
dated rather than maintained. The date in the filename is the statement that they are history.

## What it replaced, and why each part of it was wrong

Before 2026-09-23 the tree had grown by accretion:

- a `runtime/` and a `runtimes/` directory **one letter apart**, holding three documents and one. The
  second was named after a build step, `scripts/build-runtimes.sh`, rather than after a subject, which
  is why it never got a second occupant.
- three directories holding exactly one document each — `console/`, `runtimes/`, `decisions-pending/`.
- one document loose at the root with no directory at all (doc-22).
- documents filed away from their subject: the crt's document in `toolchain/` while the crt lives in
  `runtime/`; the deleted stat interposer's in `abi/` while what survives of it is a rule about the
  link line.

⚠ **`decisions-pending/` is the one worth remembering.** The decision it was waiting on was taken on
2026-09-21 and the path still said "pending" two days later. Nothing updates a path, and nobody notices
that nothing did — which is the whole argument for keeping a status in the document's first line.

## The measurement that made the move free

Seven agents reviewed one directory each on 2026-09-23 and every one was told to *report* the moves it
would make rather than make them, so the layout could be decided once instead of seven times. Three of
them independently measured the same thing:

**Every citation in this repository is by id.** `doc-4`, `See doc-12`, `doc-22` — from `CLAUDE.md`,
`tools/*.sh`, `tests/*/build.sh`, `runtime/**`, the decisions, the tasks and the documents themselves. A
grep of the whole tree for `docs/console`, `docs/toolchain`, `docs/abi`, `docs/runtime`, `docs/runtimes`
and `docs/decisions-pending` returns **zero** path references.

The tree was under `.backlog/docs/` until 2026-12-29 and moved here whole (decision-33).

So each move cost one command and nothing had to follow it. That is a property
rather than an accident, and `CLAUDE.md` states the rule that preserves it.

## If `toolchain/` gets too big

At ten it is already the largest group. The natural line when it comes is **by artefact**, not by status
or audience: the post-link set is doc-15, doc-18, doc-19 and doc-22, which is also the clean-room
cluster. Try the tag first — a tag crosses subjects and a directory cannot.

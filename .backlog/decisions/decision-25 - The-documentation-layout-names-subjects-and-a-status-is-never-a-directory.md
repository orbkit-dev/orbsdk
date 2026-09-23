---
id: decision-25
title: 'The documentation layout names subjects, and a status is never a directory'
date: '2026-09-23 10:09'
status: accepted
---
## Context

`.backlog/docs/` had grown by accretion: a `runtime/` and a `runtimes/` directory one letter apart, three
directories holding one document each, one document loose at the root, and several filed away from their
subject. doc-23 has the tree, what it replaced and why each part of it was wrong.

⚠ **This decision was written far too long, and it is the example its own bar exists to catch.** It ran
to 830 words for a filing convention. Measured against the test now in `CLAUDE.md` under "What earns a
decision record" — name an alternative that was actually available, a cost paid, and a condition that
would reverse it — only one of the three holds up: keeping a status in a path *was* the thing being
done, so there was an alternative; but the choice cost nothing beyond eight `backlog doc update` calls,
and what would "reverse" it is a document count or a taste. Two of three is a rule, not a decision.

So the operative content has moved to where it will be read: the rules are in `CLAUDE.md`, the tree and
the measurement are in doc-23. What is left here is the one line that is genuinely a decision, kept
because the id is already cited.

## Decision

**A documentation directory names a subject. A status is never a directory. A subject with one document
does not get a directory.** Applied 2026-09-23; `console/`, `runtimes/` and `decisions-pending/` were
removed and eight documents moved.

The rules as a session must follow them: `CLAUDE.md`, "Where a document goes". The tree, what it
replaced and the measurement that made the moves free: **doc-23**.

## Consequences

- **Moving a document stays free, and that is worth protecting.** Cite a document by id, never by path.
  Anything hard-coding `.backlog/docs/<dir>/` breaks the next layout change.
- **This decision is also the receipt for the bar.** After 25 decisions, nine had no stated reversal
  condition and two were conventions with no alternative behind them; this was one of the two. The bar in
  `CLAUDE.md` exists because writing a decision record feels like diligence, so the count only ever
  rises. A record that cannot name all three parts belongs in `CLAUDE.md`, a `backlog doc`, `plan.md`, or
  the task.
- **What would reverse the layout itself**: a document count where a flat tree reads better than four
  directories. At 23 the three real groups earn their names; at half that they would not, and the right
  move then is to flatten rather than to keep directories holding one thing each — the mistake this
  undid.

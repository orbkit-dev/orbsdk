---
id: doc-23
title: The documentation layout as it stands
type: guide
created_date: '2026-09-23 10:49'
updated_date: '2026-12-31 16:00'
---
The rules are in `CLAUDE.md` under "Where a document goes". This is the tree that they produce.

| directory | subject | a good first document |
|---|---|---|
| `console/` | working with the consoles, and what they do that a program sees | doc-4 (PlayStation 4), doc-29 (PlayStation 5), doc-41 (the console test) |
| `abi/` | the kernel's structures and numbers | doc-8, doc-34 |
| `runtime/` | orbsdk's own runtime code: crt, C library, overrides, liborbis | doc-20, doc-11, doc-33 |
| `ports/` | third-party source and the patches on it | doc-13 |
| `toolchain/` | how a program is built, converted and packaged | doc-10, doc-16, doc-12 |
| `decisions/` | choices, with what each cost and what would reverse it | |

Everything cites a document by its id and never by its path, so moving one is a single `git mv`. Before 2026-09-23 there
were directories for single documents, and one named after a status, `decisions-pending/`. The decision in it had been taken
two days earlier: nothing updates a path. That is why a status is the first line of a document.

When `toolchain/` becomes too large, split it by artefact and not by status or reader. A tag is cheaper and crosses
subjects; try that first.

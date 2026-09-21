# orbsdk — agent rules

The full working rules are in `CLAUDE.md`; read it. The rule below is repeated here because it
is the one most often broken.

If you were asked to write a clean-room replacement, do not open the existing solution. Your prompt
names what that covers, and `CLAUDE.md` § Clean-room work says why.

### Documentation does not live in source files

**Hard rule. Prose documentation goes to `backlog doc`, not into the code.**

```sh
backlog doc create "Why the link line is ordered this way" -p toolchain -t guide
```

Then the source file carries a pointer to it and nothing else:

```c
/* Link order is load-bearing; see doc-N. */
```

Where the line falls:

| what | where |
|---|---|
| What a function, type or variable is or does — a sentence or two | in the code, as a comment |
| A non-obvious line that needs one clause of explanation | in the code |
| Anything heading toward ~20 lines of prose: rationale, measurements, failure modes, history, alternatives considered | a document, with a pointer from the code |
| Why a choice was made, and what would reverse it | a decision record, not a document |

If you find yourself writing a comment block and it keeps growing, stop: that is a document being
written in the wrong place. Create the document, move the prose, leave the pointer.

Why: prose in source files cannot be found without reading the file it sits in, cannot be read
without loading that whole file into context, and rots silently when the code beneath it changes.
This is the single habit that produced 405 `⚠` markers and a 2:1 comment-to-code ratio in the
toolchain file this repository replaces. That body of prose is valuable — and it is in the wrong
place, which is why a stranger has to read a lab notebook to use the tool.

<!-- BACKLOG.MD GUIDELINES START -->
<!-- backlog.md-instructions-version: 1.52.0 -->
<CRITICAL_INSTRUCTION>

## Backlog.md Workflow

This project uses Backlog.md for task and project management.

**At the beginning of each conversation in this project, run `backlog instructions overview` before answering or taking action. Re-read it only if you have not read it yet in the current conversation.**

Use the overview to decide whether to search, read, create, or update Backlog tasks.

Before task lifecycle actions, read the matching detailed guide:
- `backlog instructions task-creation` before creating or splitting tasks
- `backlog instructions task-execution` before planning, changing status or assignee, adding a plan or implementation notes, or implementing task work
- `backlog instructions task-finalization` before checking acceptance criteria, writing final summaries, or moving tasks to terminal statuses

Use `backlog <command> --help` before running unfamiliar commands. Help shows options, fields, and examples.

Do not edit Backlog task, draft, document, decision, or milestone markdown files directly. Use the `backlog` CLI so metadata, relationships, and history stay consistent.

</CRITICAL_INSTRUCTION>
<!-- BACKLOG.MD GUIDELINES END -->

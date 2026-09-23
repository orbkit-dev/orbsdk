# orbsdk

The PlayStation 4 SDK: one repository, one version, one artifact. Replaces the `orbis-compat` +
`orbis-porting-kit` + OpenOrbis arrangement with an owned sysroot.

**Read `plan.md` first.** It holds the diagnosis, the open measurements
(M1–M5), the gates (G1, G2) and the phases. This file holds only working rules.

## Git workflow

Work happens on feature branches. A branch lands on `main` as **one squashed commit**, and only once
the work on it is finished. Never commit directly to `main`.

```sh
git switch -c <topic>          # e.g. libcxx-from-source, abi-truth-table, orbis-sdk-root
# ... work, commit as often as is useful ...
git switch main && git merge --squash <topic> && git commit
git branch -D <topic>
```

Why: without this the repository takes hundreds of commits a week, most of them state churn rather
than work. Inside a branch, commit as often as it helps. Only the squashed result is history.

One branch = one task = one context window. If a branch will not fit in one context window, it is
two tasks.

### Two features at once

Do not stash and do not switch branches mid-task. Open a worktree:

```sh
git worktree add ../orbsdk-<topic> -b <topic>
# ... work there; it is a second checkout of the same repository ...
git switch main && git merge --squash <topic> && git commit
git worktree remove ../orbsdk-<topic> && git branch -D <topic>
```

Each worktree is its own checkout with its own build directory, so two builds never fight over one
tree and neither loses its state to a branch switch. `git worktree list` shows what is open;
`git worktree prune` cleans up after a manually deleted directory.

Merge each one back the same way, separately. A worktree is a second workspace, not a second history.

Commit messages: Conventional Commits. The subject says what changed; the body says why, or cites a
decision by id (`See decision-6.`). Reasoning belongs in a decision record, not in the log.

## Task tracking

Backlog.md, with `backlog_directory: .backlog`. Tasks carry the prefix `ORB`; milestones are the
phases from `plan.md`.

**Task state is gitignored for now** — `tasks/`, `drafts/`, `archive/`, `completed/`, `milestones/`.
It is scaffolding while the project has no external users and gets committed once the history is
worth carrying. **Decisions, documents and `config.yml` are tracked from the start**, because an
untracked decision does not survive a lost laptop and no agent on another machine can read it. See
decision-12.

When task state does get committed: the state transition rides along with the commit that does the
work. Never a commit whose only content is a task-status change.

Work through the CLI, not by editing files under `.backlog/` — the guidelines at the end of this file
say so, and they are right about metadata, ids and filenames. Two gaps where the filesystem is the
only route, both verified against the CLI rather than assumed:

- `backlog decision create` takes a title and a status but no body, so the Context / Decision /
  Consequences sections are written into the created file afterwards. Create through the CLI, then
  fill.
- `backlog task edit --dep` **replaces** the whole dependency list; it does not add one. Pass every
  dependency in one call (`--dep ORB-11,ORB-16`).
- Neither `backlog doc` nor `backlog decision` has a delete command. Removing one is `rm` on the
  file. Ids are derived from what exists, so the next create reuses the freed number.

## Where knowledge lives

| kind | place | who loads it |
|---|---|---|
| working rules | this file | every session, always |
| diagnosis, phases, measurements | `plan.md` | read at the start of planning work |
| decisions, with context and consequences | `.backlog/decisions/` (tracked) | cited by id from code and `plan.md` |
| facts measured on hardware | `abi/orbis_abi.h` as `static_assert`, `ABI.md` generated from it | the compiler, every build |
| rules that break the build silently | `.claude/skills/` | loaded on demand when the task matches |
| narrative record of investigations | `ps4-mesa-docs` (separate repo) | on request only; not a build input |
| task state | `.backlog/` (local until mature) | the agent working the task |

Rule: a document is written when a **decision** is made, not when code is written. Code carries a
pointer (`/* see decision-6 */`), never the reasoning. This is what replaces the 405 `⚠` markers in the
repositories this one supersedes.

### What earns a decision record

**Name all three, or it is not a decision.** Writing one feels like diligence, which is why the count
only ever goes up: after 25 of them, nine had no stated reversal condition at all, and two turned out to
be conventions with no alternative behind them.

1. **An alternative that was actually available.** Not "we could have not done this" — a second way that
   someone would plausibly have taken.
2. **A cost paid for choosing.** If the choice cost nothing, there was no contest, and a record of an
   uncontested choice is a rule dressed up as a decision.
3. **A condition that would reverse it.** If nothing could reverse it, it is a fact; if only a recount
   or a taste could, it is a convention.

Where the rest goes: a rule with no alternative is a line in **this file**; a measurement is a
**`backlog doc`**; the order of the work is **`plan.md`**; what a task is waiting for is the **task**.

⚠ A superseded decision stays as a file with a pointer at what replaced it — `decision-7` and
`decision-18` are the shape. Removing one is `rm` and frees its id, which breaks every citation by
number.

### Where a document goes

A directory under `.backlog/docs/` names a **subject**, and it matches the word the source tree already
uses for it — `runtime/` means `runtime/crt`, `runtime/libc`, `runtime/libc-fixes`, `runtime/liborbis`.

- **A status is never a directory.** It goes in the document's first line, where the same edit that
  changes the fact changes the statement. A `decisions-pending/` directory once held a question that had
  been settled two days earlier, because nothing updates a path.
- **No directory for a single document.** One subject, one directory, from two documents up.
- **One document at the root**, and only because this file names it: `doc-4`, the console guide.
- **Cite a document by id, never by path.** That is what keeps a move free — one
  `backlog doc update <id> -p <dir>` and nothing follows it. Anything hard-coding `.backlog/docs/<dir>/`
  breaks the next layout change and should be refused in review.

A **tag** is cheaper than a directory and worth trying first: `clean-room` collects doc-9, doc-18, doc-19
and doc-22 across three subjects, which no tree can do. See doc-23 for the layout as it stands.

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

## Paths

Every script sources `scripts/env.sh` and takes its paths from there (`ORBSDK_ROOT`, `ORBSDK_SDK`,
`ORBSDK_LLVM_BIN`, `ORBSDK_SYSROOT`, `ORBSDK_CONSOLE`, …). A new script does the same
and does not resolve a path of its own. Each path has one override variable, listed at the top of
env.sh; with none set, everything is found beside this checkout. `cmake/orbsdk.cmake`
resolves the same defaults itself, so a CMake build needs no environment either. ORB-2.

## Clean-room work

Some tasks replace code whose licence this repository cannot carry: orbis-tls.ld (ORB-4), create-fself
and create-gp4 (ORB-26), the NID database and stub generator (ORB-12). A clean room is done like this:

- **A fresh agent writes the replacement.** Spawn it without this session's context — a new agent, never
  a fork. A session that has seen the existing solution does not write the new one.
- **Its prompt forbids reading the existing solution** and names what that covers: the files, the
  repositories, the release archives. It writes from zero.
- **It gets facts, not code**: specifications, interface requirements, measurements, and behaviour read
  off working output (`readelf` of a binary that ran, strings a tool looks up, the symptom a wrong layout
  produces). The orchestrating session may prepare this fact sheet and may test and review the result,
  but it never edits the result with anything taken from the original.
- **Record the provenance in a document**: what the writer was given and what it was forbidden to read.

orbis.ld (ORB-4) predates this rule. It was written by the orchestrating session without opening link.x
or orbis-tls.ld, and it stays as it is (doc-9).

## The console

Read doc-4 before building anything that runs on the PlayStation 4. In short: deploy over FTP on
port 2121 to `/data/pkg` and a person installs and launches it; results go to stdout, which is klog,
and never to files on `/data`; a SIGSYS crash report immediately after the program's last line is
this console's normal exit, not a failure.

## Scope

Task tracking for the product forks (RetroArch, OpenGothic, sonic3air, mesa-ps4, SDL2) lives **here**,
labelled, not in those repositories. They carry upstream history and are rebased onto it; task churn
in a rebased branch costs on every rebase.

### Porting a fork onto orbsdk

Each product fork gets a branch named **`orbsdk`**, cut from its current PS4 branch (usually
`ps4-support`). Everything that makes the port build and run on orbsdk goes there — and only there.

- **The PS4 branch is not touched.** It still builds against the predecessor SDK and is what the
  known-good release comes from. Both must be installable side by side on the console, so the orbsdk
  build uses its own title id (OpenGothic: `TMPS10023` beside `TMPS10021`).
- **The orbsdk branch may drop the predecessor.** It does not have to keep building against the SDK's
  libc++ 11 or the overlay's workarounds. When orbsdk makes a workaround unnecessary, delete it there
  (OpenGothic's `ps4/cxx20shim/` was deleted this way) rather than guarding it with a switch.
- **The orbsdk build is driven from this repository** (`tests/<port>/build.sh`), which refuses to run
  unless the fork is on its orbsdk branch.
- **Merge the orbsdk branch into the PS4 branch** when the port runs on orbsdk on hardware and the
  maintainer decides the predecessor build is no longer needed. That merge is the port's migration.

Repositories this one absorbs — `orbis-compat`, `orbis-porting-kit` — are not forks and get no orbsdk
branch; their workarounds are removed when they merge in (ORB-22).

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

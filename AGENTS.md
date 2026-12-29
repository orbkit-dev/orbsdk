# orbsdk — agent rules

The full working rules are in `CLAUDE.md`; read it. The rule below is repeated here because it
is the one most often broken.

If you were asked to write a clean-room replacement, do not open the existing solution. Your prompt
names what that covers, and `CLAUDE.md` § Clean-room work says why.

### Documentation does not live in source files

**Hard rule. Prose documentation goes to a document under `docs/`, not into the code.**

A document is `docs/<subject>/doc-N - <Title>.md`, a decision is `docs/decisions/decision-N - <Title>.md`.
Both are written by hand, with the frontmatter of the ones beside them. N is one above the highest in use:

```sh
find docs -name 'doc-*.md' -o -name 'decision-*.md' | grep -oE '(doc|decision)-[0-9]+' | sort -t- -k1,1 -k2,2n -u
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

### Tasks are in beads

`bd ready --exclude-type epic` lists the work. `CLAUDE.md` § Task tracking has the rules. If you work in a
worktree, do not run `bd`; report to the session in the main checkout.

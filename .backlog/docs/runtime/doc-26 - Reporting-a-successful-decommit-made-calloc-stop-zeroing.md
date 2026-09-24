---
id: doc-26
title: Reporting a successful decommit made calloc stop zeroing
type: guide
created_date: '2026-09-24 09:18'
---
Moved out of `runtime/libc/patches/0004-jemalloc-page-hooks.patch` by ORB-68. The patch carried about
thirty-five lines of prose inside a C comment, and its own header said so: *"CLAUDE.md says this is a
document with a pointer rather than a comment. ORB-68 moves it and reduces this to the rule; it is left here
until then because a maintainer editing these hooks must not have to go looking for why reporting a
successful decommit is forbidden. Do not shorten it before ORB-68 lands."*

⚠ So the constraint that kept it in the patch is real and survives the move: **the rule stays at the call
site**, in a form short enough to read while editing, and only the derivation comes here. A maintainer who
reads `return (!commit);` and wonders why must not have to open a document to learn that decommit is refused
on purpose.

## The rule, which is also still in the patch

`__orbsdk_pages_commit` answers success for commit and **failure for decommit**, for pages the provider owns.
Direct memory is committed when it is carved and a `MAP_FIXED` mapping over it would replace physically
backed pages of ours, so committing is nothing to do and success is the truth. Decommitting is not.

## Why a successful decommit made `calloc` stop zeroing

The first version returned `false` — success — for **both** directions. jemalloc reads a successful decommit
as a promise that the pages are gone and will come back untouched. `arena.c`'s `arena_stash_dirty` does:

    decommitted = !chunk_hooks->decommit(...);
    if (decommitted) { flag_unzeroed = 0; flags = CHUNK_MAP_DECOMMITTED; }
    else             { flag_unzeroed = chunk_purge_wrapper(...) ? CHUNK_MAP_UNZEROED : 0; }

So a success stamped the run `CHUNK_MAP_DECOMMITTED`, cleared `flag_unzeroed`, and **skipped the purge** —
which is where `pages_purge`'s careful *"these pages stay, so they stay unzeroed"* answer lives. When the run
was later reused for a large allocation with `zero = true`, `arena_run_split_large_helper` took the branch
commented *"The run is untouched, and therefore zeroed"* and did **no memset at all**.

`calloc` returned its previous occupant's bytes.

## What that looked like from the outside

That was ORB-63. RADV's 14-entry stage array came back from `calloc` dirty, and `ralloc_free(stages[2].nir)`
took a `#GP` on `0x0500000000001464`.

⚠ A **non-canonical** address, which is what stale heap content looks like — and what a lost mapping does
not. That distinction is what pointed at zeroing rather than at the mapping, and it is the reason the
diagnosis landed on the right side.

## Why refusing is safe in the other direction

Refusing the decommit sends jemalloc down the purge branch instead: `pages_purge` reports the pages unzeroed
because they are, and the run is zeroed on reuse.

And commit cannot be reached in a state that would need the refused answer: it is only reached with
`flag_decommitted` set or `!*commit`, and a direct-memory chunk can be neither once decommit always fails,
because `__orbsdk_pages_map` forces `*commit = true`.

## ⚠ A second place with the same shape, dormant rather than absent

`chunk.c`'s `chunk_dalloc_wrapper` has this shape at chunk granularity. It is dead here **only** because
`JEMALLOC_MUNMAP` is defined and `chunk_dalloc_mmap` returns first. It would come alive the day
`__orbsdk_pages_unmap` starts failing — so anything that makes unmap fallible has to revisit it.

## The regression test

`tests/g1-smoke`'s `calloc.zero` line: eight rounds of 96 KiB dirtied, freed and re-`calloc`'d, every byte
checked for zero. It has passed on every console run since, and a nonzero byte there means jemalloc is
skipping the memset because a decommit claimed success again.

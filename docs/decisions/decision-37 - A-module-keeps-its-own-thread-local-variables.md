---
id: decision-37
title: 'A module keeps its own thread-local variables'
date: '2026-12-31 13:30'
status: accepted
---
## Context

The PlayStation 4's loader keeps a thread's block of thread-local variables when a module is unloaded, and gives it to the
next module that gets the same number. The new module then starts with the old one's values. In RetroArch on 2026-12-31
the core `2048`, loaded after `fceumm`, used the malloc arena that `fceumm` had left in such a variable, and jumped to an
address in the unloaded core. Loading the same core again worked, because the old values still fitted.

A thread that is older than the module has such a block too, so code that runs once at load cannot repair it.

## Decision

**A module is linked with `crttls.o`, which has its own `__tls_get_addr`.** A module keeps the variables of each thread in memory that it maps itself, found
through a `pthread` key, and starts them from its own `.tdata`. Unloading the module deletes the key and unmaps the memory.
The linker script gives the start and the end of the variables. An executable is not affected: its variables are at a fixed
offset (decision-24).

## Alternatives

- **Never unload a module.** It needs no code, but a core that is loaded again would keep its old state, and RetroArch loads
  a core several times to read its description.
- **Mark the loader's block and start it again when the mark is old.** The block has the size of the first module that used
  it, which may be smaller.

## Cost

Each thread that uses a module takes 16 KiB for it, and each module one of the process's `pthread` keys. An access calls
`scePthreadGetspecific` in place of the loader's function.

## What would reverse it

A measurement that the loader starts a new module's variables from their first values in every thread, on both consoles.

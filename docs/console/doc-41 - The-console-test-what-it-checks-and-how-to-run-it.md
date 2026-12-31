---
id: doc-41
title: 'The console test: what it checks and how to run it'
type: guide
created_date: '2026-12-31 15:00'
---
`tests/console` is one program for both consoles. It checks what no computer can: that the SDK's libraries work on the
hardware. Run it after a change in `runtime/`, `sysroot/` or `tools/orbis-elf.py`, and on a new firmware.

```sh
tests/console/build.sh                           # a package, ORBS00041
ORBSDK_TARGET=prospero tests/console/build.sh    # a title's directory, ORBS00030
```

doc-4 says how a package gets to the PlayStation 4, doc-29 how a title gets to the PlayStation 5. The program needs no pad and
shows no picture. It ends by itself after a few seconds.

## Reading the result

Every line in the console's log starts with `[test]`. A check is one line, `ok` or `FAIL`. The last line is
`PASS: N passed, 0 failed`, or `FAIL` with the numbers.

- **No last line** means that the program did not end as it should, also when every check above it passed: the line is
  written by a `thread_local` object of the main thread, which `exit` destroys.
- A failed check makes the program end with status 1, so the console also shows an error (doc-38).
- `begin` has the commit that the program was built from.

## What is in it

| part | what it checks |
|---|---|
| `libc.c` | the thread-local block, `printf` and `strtod`, `libm`, `malloc` from eight threads, `calloc`, `sysconf`, `mmap`, `arc4random` |
| `cxx.cpp` | the order of initialisation, exceptions in two threads, streams, wide characters |
| `files.cpp` | `std::filesystem`, relative paths, `realpath`, `glob`, a mapped file |
| `signals.cpp` | a handler that reads and changes registers, `getcontext` and `swapcontext` |
| `threads.cpp` | attributes, processors, the smallest stack, condition variables, `thread_local` destructors, clocks, timers |
| `network.cpp` | `SOCK_CLOEXEC` and `SOCK_NONBLOCK`, `accept4`, `pipe2`, and `getaddrinfo` with the console's DNS servers |
| `modules.cpp` | `dlopen`, loading and unloading, thread-local variables in a module, a module that uses the program's functions |

On 2026-12-31 the PlayStation 5 passed all of it, 97 checks, on firmware 13.60. That answered two questions of `plan.md`. The
console loads a program's own modules from `/app0`, with thread-local variables that work in threads older than the module.
And a title may run code that it wrote itself: the runtime's arena for generated code calls a stub in it, and returned.

The impossible stack in `test_last` comes last because the console's thread library cannot create a thread after it.

## The programs before it

Until 2026-12-31 there were eight programs: `g1-smoke`, `libc/hello`, `thread-local`, `ucontext`, `prospero-hello`,
`prospero-runtime`, `prospero-media`, `sony-structs`, and the probe in `prospero-abi`. Their checks are here. Their
measurements are finished: the logs are in `abi/measure/`, the results in `abi/orbis_abi.h`, `abi/prospero_abi.h`, doc-8,
doc-33, doc-34, doc-35 and doc-37. Documents that name one of them mean the sources up to commit `8948411`, where they
can be built again to repeat a measurement on another firmware.

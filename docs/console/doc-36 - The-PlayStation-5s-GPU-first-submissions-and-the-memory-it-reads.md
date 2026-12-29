---
id: doc-36
title: 'The PlayStation 5''s GPU: first submissions and the memory it reads'
type: guide
created_date: '2026-12-29'
updated_date: '2026-12-29'
tags:
  - prospero
---
**Status: measured on one PS5 on firmware 13.60, on 2026-12-29, in two runs of a probe written for the Mesa fork.
The probe is not in this repository. The memory results are the same in both runs. Later that day Mesa's Vulkan driver
ran a compute shader and drew a triangle offscreen from the same kind of memory, in one run, with every value right.**

## 1. Submitting

Link `libSceAgc` and `libSceAgcDriver` (decision-34).

- **`sceAgcInit(8)` comes first.** It returned 0, and then three of three streams finished. Without it
  `sceAgcDriverSubmitDcb` returned 0 too, but the stream had not finished after 2 s. That was one run; after the title ended
  the system reset the GPU, and the console went on working. ⚠ So a return value of 0 does not say that the stream runs.
  What the argument 8 means is not known, and no other value was tried.
- **`sceAgcDriverSubmitDcb`** takes a pointer to a description of the stream: the address, 64 bits at `+0`, and the
  size in 32-bit words, 32 bits at `+8`. The probe passed 32 bytes with the rest 0.
- Each stream held a `WRITE_DATA` and a `RELEASE_MEM` packet, and both values arrived in memory.
- From the submission to the value of `RELEASE_MEM` took 14.6 to 15.8 ms. The reason is not known.
- `sceAgcDriverGetTFRing` returned 0 and gave the address `0xff0000000` and the size `0x20000`.
- `sceAgcDriverGetGpuRefClks` returned `0x8a6d0001` in both runs, before `sceAgcInit`. It looks like an error code.

## 2. Memory

`sceKernelAllocateMainDirectMemory` with type `0xc`, 256 MiB, aligned to 2 MiB, then `sceKernelMapDirectMemory` with
protection `0x33`: both return 0. The command processor read a stream from such memory and wrote to it.

| `sceKernelMprotect` on that mapping | returns | a write by the CPU |
|---|---|---|
| `0` | 0 | `SIGSEGV` |
| `0x33` | 0 | works |
| `0x30` | 0 | `SIGSEGV` |

Direct memory of type `0x3` or `0xb` can be mapped over a part of the mapping, at the same address, with the flag `0x10`.
Mapping the first memory back works, and so does releasing the other.

`sceKernelGetDirectMemorySize` gives 12288 MiB. doc-33 has the types' speed for the CPU, and doc-35 the type for
the screen.

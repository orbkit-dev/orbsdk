---
id: doc-36
title: 'The PlayStation 5''s GPU: first submissions and the memory it reads'
type: guide
created_date: '2026-12-29'
updated_date: '2026-12-30'
tags:
  - prospero
---
**Status: measured on one PS5 on firmware 13.60, on 2026-12-29, in two runs of a probe written for the Mesa fork.
The probe is not in this repository. The memory results are the same in both runs. Later that day Mesa's Vulkan driver
ran a compute shader and drew a triangle offscreen from the same kind of memory, in one run, with every value right.
Sections 3 and 4 come from that driver's tests on the same console, on 2026-12-29 and 2026-12-30.**

## 1. Submitting

Link `libSceAgc` and `libSceAgcDriver` (decision-34).

- **`sceAgcInit(8)` comes first.** It returned 0, and then three of three streams finished. Without it
  `sceAgcDriverSubmitDcb` returned 0 too, but the stream had not finished after 2 s. That was one run; after the title ended
  the system reset the GPU, and the console went on working. ⚠ So a return value of 0 does not say that the stream runs.
  What the argument 8 means is not known, and no other value was tried.
- **`sceAgcDriverSubmitDcb`** takes a pointer to a description of the stream: the address, 64 bits at `+0`, and the
  size in 32-bit words, 32 bits at `+8`. The probe passed 32 bytes with the rest 0.
- Each stream held a `WRITE_DATA` and a `RELEASE_MEM` packet, and both values arrived in memory.
- From the submission to the value of `RELEASE_MEM` took 14.6 to 15.8 ms. The probe gave no suspend point,
  which explains it (section 3); the probe was not run again with one.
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

## 3. The suspend point

**Call `sceAgcSuspendPoint` after each submission.** A program that submits work and never calls it has two problems.

**The system kills it at close.** Seven seconds after the `KillApp()` line of a close from the menu, klog had:

    ### Can't suspend pid:<pid> by timeout.  (No suspendPoint for 60sec)
    # exception: 0xa0d0c00f (CPU_FAULT_SUSPENDPOINT_TIMEOUT_IN_SUSPEND_ASYNC)

With the call, the system suspended the program in 82 to 88 ms and closed it, in four of four runs.

**Small work starts late.** The time from the submission until the program saw the end of the work:

| one small submission | shortest | longest |
|---|---|---|
| without the call | 262 us | 16782 us |
| with the call | 22 us | 177 us |

In a second program, which submitted small work for seconds, the longest was 14.8 ms without the call and 0.5 ms with it.
That program showed no picture for 32 s and was not slowed down.

The call has a price behind large work, because something then waits for the earlier work. With the call after each of eight
fills of 128 MiB, a submission took 335 us on average, against 11 us for a single fill. The eight fills without the call were
not measured on this console. The wait can also be in the call itself: it took 5 us or less in the small test, but in
OpenGothic about 50 us while the game loaded (4429 calls) and about 10 us in the game (299 calls in 5 s, 3 ms in all). So
one call after each submission is still right.

The PlayStation 4 has the same rule with another call, `sceGnmSubmitDone` (doc-4, section 6).

## 4. Tessellation and geometry shaders

**The program maps the ring for the tessellation factors itself.** `sceAgcDriverGetTFRing` gives the address
`0xff0000000` and the size `0x20000`, but nothing is mapped there. The first draw with tessellation faulted:

    # GPU Protection fault. hub:0 vmid: game process1 client:TCP(8) access:Write permission:0x5
    # reason: Unmapped page access, Protection fault addr(VA): 0x0000000ff0000000

Direct memory mapped at that address solves it.

**Two system calls tell the GPU how the shaders use the rings.** Values that a program writes to the registers
`VGT_TF_RING_SIZE` and `VGT_HS_OFFCHIP_PARAM` in its own stream have no effect.

| call | arguments | value when a program starts |
|---|---|---|
| `sceAgcDriverSetTFRing` | address, size in bytes | `0xff0000000`, `0x20000` |
| `sceAgcDriverSetHsOffchipParam` | upper half, lower half of the register's value | 0, 0 |

Both have to agree with the shaders. If they do not, draws lose all their patches, with no error. Mesa's shaders use a
ring of `0x1e000` bytes and the parameter `0x9f`. Of 1500 draws:

| ring size, parameter in the system | draws without a picture |
|---|---|
| `0x20000`, `0x9f` | 184 to 192, in several runs |
| `0x1e000`, `0x9f` | 0 |

With shaders built for `0x20000`, the system's own size, the parameters `0x9f`, `0x7f`, `0x3f` and `0x1f` lost no draw, and
0 lost 540.

**A geometry shader has to use NGG,** the newer of the GPU's two geometry paths. The older path needs `VGT_GSVS_RING_SIZE`.
That register and `VGT_ESGS_RING_SIZE` read back as 0 after a program wrote them, while `GE_PC_ALLOC`, written the same
way, kept its value. So did `GE_CNTL`, `VGT_GS_ONCHIP_CNTL`, `GE_MAX_OUTPUT_PER_SUBGROUP`, `GE_NGG_SUBGRP_CNTL`,
`VGT_GS_MAX_VERT_OUT` and `VGT_SHADER_STAGES_EN`. No system call for this ring was found. On the older path the first draw with a geometry shader hung
the GPU, in two of two runs; 300 draws with NGG were right in both.

⚠ A register that reads back as 0 is not proof by itself: `VGT_TF_RING_SIZE` reads 0 too, although the system has set a
ring. The lost patches and the hang are the evidence.

## 5. Where the numbers come from

The recordings are the Mesa work's and stay outside the repository, because a recording holds identifiers of the console.
Section 3: `tri-1.log` (killed at close), `tri-2.log` and `tri-3.log` (closed with the call), `stall-1.log`. Section 4:
`cts-1.log` (the fault), `tess-1.log`, `tess-2.log`, `reg-log.txt`, `reg-log2.txt`, `geom-log.txt`.

---
id: doc-35
title: 'Picture, sound and pad on the PlayStation 5 without a GPU'
type: guide
created_date: '2026-12-29'
updated_date: '2026-12-29'
tags:
  - prospero
---
**Status: measured on one PS5 on firmware 13.60, on 2026-12-29, with `tests/prospero-media` (orb-ps5.6). The
console was watched over Remote Play.**

A title built by orbsdk shows a picture drawn by the CPU at 60 frames a second, plays sound and reads the pad.
Sound and pad take the calls the PlayStation 4 takes. The picture does not.

## 1. Registering a picture

The functions are `sceVideoOutSetBufferAttribute2` and `sceVideoOutRegisterBuffers2`. Twelve files of the
console's system import the second, and one imports the older `sceVideoOutRegisterBuffers`, which was not tried in
a way that says anything about it. Both are named in `nids/prospero`, and orbabi does
not declare them yet. Their arguments were read from `libSceVideoOut` and its callers.

    void    sceVideoOutSetBufferAttribute2(attribute, u64 format, u32 tiling, u32 width, u32 height,
                                           u64 option, u32 at_0x30, u64 at_0x28)
    int32_t sceVideoOutRegisterBuffers2(handle, set, first, buffers, count, attribute, u32 category, option)

The attribute is 0x50 bytes: tiling at `+0x04`, width `+0x0c`, height `+0x10`, option `+0x18`, format `+0x20`. A
buffer is 0x20 bytes: the pixels' address, the address of compression data or null, and two words that are zero.

| argument | value | answer |
|---|---|---|
| format | `0x8000000022000000`, bytes R G B A | accepted, colours right |
| format | `0x8000000000000000`, bytes B G R A | accepted, colours right |
| tiling | 0 | accepted; the layout of section 2 |
| tiling | 1, linear on the PlayStation 4 | `0x80290007` |
| size | 1920 x 1080 | accepted, picture right |
| size | 3840 x 2160 | accepted and flipped; nobody was asked about its picture |
| size | 1280 x 720 | `0x80290005` |

The rest is as on the PlayStation 4: `sceVideoOutOpen(0xff, 0, 0, NULL)`, flip rate 0, and
`sceVideoOutSubmitFlip(handle, index, 1, arg)`. No GPU submission is needed.

- **Memory.** `sceKernelAllocateMainDirectMemory` with type `0xc`, mapped with protection `0x33`, aligned to 2 MB.
  ⚠ Type `0xb` registers too and shows black specks that vanish slowly: the display does not see what is still in
  the CPU's cache.
- **Unregistering** a set that is on the screen gives `0x80290009`. Flip to index -1 first; then it succeeds
  at once. A set number that is taken gives `0x80290010`.
- `sceVideoOutGetFlipStatus` writes 128 bytes and `sceVideoOutGetResolutionStatus` 48. The second says
  3840 x 2160 whatever is registered. A buffer sized for the PlayStation 4's flip status is too small.

## 2. The pixel layout

It is AMD's `64K_R_X` for 16 pipes, 4 bytes per pixel, as Mesa's addrlib describes it (`gfx10SwizzlePattern.h`,
without RB+). A block is 64 KB and holds 128 x 128 pixels. Blocks lie row by row, 15 in a row at 1920. Address bits
within a block, from bit 2:

    X0 X1 Y0 Y1 Y2 X2 X3^Y3 X4^Y4 Y5^X6 X5^Y6 Y3 X4 Y6 X6

It was found from a photograph of a linear picture shown as tiled: of the 249 layouts in the tables
this one matched best, with 82 % of the pixels. The runner-up, `64K_Z_X`, differs from it in few pixels, and there the photograph agrees with
`R_X` in 69 % and with `Z_X` in 11 %. The proof is the next run, whose picture was right.

Every bit is an XOR of bits of x and bits of y, so an address is `table_x[x & 127] ^ table_y[y & 127]`, and four
neighbouring pixels are contiguous. Converting a frame costs 1.6 to 2.1 ms at 1080p and 8.5 ms at 2160p on one core.

## 3. Sound

| `sceAudioOutOpen(user, 0, 0, 256, 48000, format)` | answer |
|---|---|
| user `0xff`, format 1, int16 stereo | works, heard |
| user `0xff`, format 5, float 8 channels | works |
| the user who is logged in | `0x80260011` |

`sceAudioOutOutput` blocks for one grain and returns 256, the number of frames; the PlayStation 4's driver only
tests for a negative value. The port ran at its rate without a volume being set. Whether it is audible then was not
asked, so set it. Closing gives the port back: it opened four times in one process with the same handle.

## 4. Pad

`scePadOpen(user, 0, 0)` wants the user who is logged in. `scePadReadState` writes 120 bytes and
`scePadGetControllerInformation` 28. Buttons, sticks and triggers are where `OrbisPadData` has them, with the same
bits; the ones the system keeps were not looked at. Bit 31 appeared once; it is not a button.
Motion, touch positions, vibration and the light were not looked at.

## 5. SDL2

The fork's PlayStation 5 driver is `src/video/prospero`: one full-screen 1080p window whose framebuffer is converted
to the screen's layout for each frame, and so the software renderer. Sound and pad are the PlayStation 4's drivers
over `src/core/prospero/SDL_prospero_sce.h`. `examples/sdl2` ran on 2026-12-29 at 60 frames a second, with sound and
the pad, and ended by returning from `main`. The same source ran on the PlayStation 4 the same day, there through
OpenGL ES. An application that insists on `SDL_RENDERER_ACCELERATED` gets no
renderer, because there is none. Losing focus and the system's events are not reported.

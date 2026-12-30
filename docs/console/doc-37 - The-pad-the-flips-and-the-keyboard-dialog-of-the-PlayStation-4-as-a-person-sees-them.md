---
id: doc-37
title: 'The pad, the flips and the keyboard dialog of the PlayStation 4, as a person sees them'
type: guide
created_date: '2026-12-30'
updated_date: '2026-12-30'
tags:
  - abi
---
**Status: measured on one PS4 on firmware 11.00, on 2026-12-30, with `tests/sony-structs` (orb-88) and its original
controller. Log: `abi/measure/sony-structs-2026-12-30.klog`.**

orbdata has the layouts of these structures from the code of Sony's libraries. This is what the code does not show.

## 1. The pad's state, `scePadReadState`

- **Buttons.** All 16 bits are as orbdata has them. L2 and R2 set their bit and also go to 255 at `+0x08` and `+0x09`.
- **Sticks.** x is 0 at the left and y is 0 at the top.
- **Axes.** x points to the right, y up out of the buttons, and z from the light bar to the person.
- **`+0x1C` is the acceleration**, in g. A pad at rest reads 1 on the axis that points up.
  ⚠ The OpenOrbis header calls this field `vel` and the angular velocity at `+0x28` `acell`: the names are swapped. No
  port reads either.
- **The angular velocity's axes and signs are not settled.** The person's turns in this run were not clean enough. The
  quaternion against it, over any movement, would settle them.
- **Touches** start at `+0x3C`, 8 bytes each: x and y as 16-bit numbers, then a number that grows with each new touch.
  The origin is the top left corner.

## 2. The pad's information, `scePadGetControllerInformation`

| offset | value | what it is |
|---|---|---|
| `+0x00` | 44.86, float | not checked; a density of the touch pad would fit |
| `+0x04`, `+0x06` | 1920, 942 | the size of the touch pad in its own units; touches in two corners fit it |
| `+0x08`, `+0x09` | 13, 13 | not checked; dead zones of the sticks would fit |
| `+0x0A` | 0 | not known |

## 3. Light and vibration

- The light's bytes are red, green, blue.
- The second byte of the vibration drives the motor in the right hand. The first one was felt, but the person could not
  say where. It leaves the left motor, by elimination.

## 4. The flips, `sceVideoOutGetFlipStatus`

| offset | value |
|---|---|
| `+0x00` | flips done since the port was opened |
| `+0x08`, `+0x10` | the time of the last flip, as `sceKernelGetProcessTime` and as the time stamp counter |
| `+0x18` | the argument of the last flip, -1 before the first |
| `+0x20` | the time stamp counter when that flip was submitted |
| `+0x30` | 0 throughout; every flip here was submitted by the CPU |
| `+0x34` | flips that wait |
| `+0x38` | the buffer on the screen, -1 before the first flip |

`sceVideoOutGetVblankStatus` gives the same for the vertical blanking: the count at `+0x00`, 60 a second, and the time
of the last one at `+0x08` and `+0x10`.

## 5. The keyboard dialog, `sceImeDialogGetResult`

The first word is 0 when the person confirms and 1 when the person cancels. A cancelled dialog leaves the text buffer
as it was. `sceImeDialogGetStatus` is 1 while the dialog is open and 2 after it.

⚠ In this run the dialog had circle to enter a letter and cross to cancel, on a console sold in Europe. That is why the
step named `confirm` in the log is the cancelled one: the person pressed cross for a letter. The package's `param.sfo`
had `ATTRIBUTE` 0. With `0x20` the same dialog on the same console entered the letter with cross (2026-12-30, title
`ORBS00043`), so `tools/make-pkg.sh` writes that. The PS4 Developer Wiki calls `0x20` the button that the system assigns
and `0x02` cross. `0x02` gave cross too (`ORBS00044`, seen by the person and not logged). A console whose own button is
circle was not tried.

A game draws its own menus as before: the value is for the system's dialogs.

---
id: decision-13
title: Mesa stays a permanent fork
date: '2026-09-20 21:12'
status: accepted
---

## Context

`mesa-ps4` is 49 local commits over upstream, 125 files, +24816/−325. The bulk is
`src/amd/common/ac_orbis_drm.c` at 10838 lines, which replaces `ac_linux_drm.c` wholesale: no libdrm,
no `/dev/dri`, no ioctl, with `sceGnmSubmitCommandBuffers`, `sceKernelAllocateDirectMemory` and
`sceVideoOut` underneath instead. Alongside it are a RADV winsys, a WSI over `sceVideoOut`, an EGL
platform, `CHIP_LIVERPOOL`/`CHIP_GLADIUS` as real families, and 97 `HAVE_ORBIS_PLATFORM` sites across
32 files.

The repository already recorded, on 2026-08-21, that nothing from this port is intended for upstream
Mesa, and chose its style accordingly: replace whole files rather than patch them, so rebases do not
fight.

Some pieces would genuinely be defensible upstream — `detect_os.h`, `futex.h`, and the
`MESA_SYSTEM_HAS_KMS_DRM` plumbing that turned 244 build errors into zero by finding Mesa's real
"no DRM kernel interface" predicate. That is good work and it generalises.

The obstacle is not technical. Mesa's review process is long, the PS4 is exotic to that project, and
the surrounding 10838-line driver replacement was never going upstream regardless, so the parts that
could land would arrive without the context that motivates them.

## Decision

Mesa stays a permanent fork. Plan the rebase cost in rather than planning to escape it.

## Consequences

- The replace-whole-file strategy is the right one and stays. It exists precisely to keep the rebase
  surface small.
- Two files will fight every rebase and are the ones to watch: `radv_queue.c` (+709) and
  `radv_cmd_buffer.c` (+706), both heavily interleaved with `#ifdef HAVE_ORBIS_PLATFORM` rather than
  replaced outright.
- The 101 `ORBIS_*` and `KOPPER_*` environment knobs in shipping code are now permanent debt rather
  than something upstream review would force us to retire. Most encode a hardware finding that was
  bisected and never folded into a constant. Retiring them becomes our own scheduled work.
- Mesa ships as a versioned overlay port consumed through `find_package`, so the fork's awkwardness
  stops leaking into every consumer even though the fork remains.
- SDL and RetroArch are the opposite case and are still worth upstreaming (ORB-29, ORB-30): both
  projects already carry console backends and platform stanzas, so the shape is one they accept.
- **What would reverse this**: not Mesa's review getting faster, but the driver replacement shrinking —
  if `ac_orbis_drm.c` ever became a backend behind an upstream interface rather than a whole-file
  replacement, the generalisable pieces (`detect_os.h`, `futex.h`, `MESA_SYSTEM_HAS_KMS_DRM`) would
  arrive with the context that motivates them, and upstreaming those would be worth the review cost.

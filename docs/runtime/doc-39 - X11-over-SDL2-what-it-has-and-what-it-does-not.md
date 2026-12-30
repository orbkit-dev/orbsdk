---
id: doc-39
title: X11 over SDL2, what it has and what it does not
type: reference
created_date: '2026-12-30 23:00'
---
**Status: OpenGothic with upstream's Tempest runs over it on both consoles (2026-12-30). The mouse is not tested.**

`runtime/x11` is one file over SDL2. Why it exists is decision-36.

## How a program uses it

```cmake
find_package(SDL2 CONFIG REQUIRED)
add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
add_subdirectory("${ORBSDK_ROOT}/runtime/x11" orbsdk-x11)
```

`X11` and `Xcursor` are then libraries that `target_link_libraries` takes, as on Linux. `scripts/fetch-x11.sh` gets the
headers first; an installed SDK has them.

CMake does not say `UNIX` for a console, so an engine that links X11 inside `if(UNIX)` has to be given it from outside:
`target_link_libraries(<engine> PRIVATE X11 Xcursor)`. ⚠ Do not set `UNIX` for the whole program instead. The zlib in
Tempest then builds its shared and its static library, and without shared libraries both are `libz.a`.

## What is there

| part | how |
|---|---|
| window | one SDL2 window; full screen through `_NET_WM_STATE`, as a window manager does it |
| events | key, button, movement, focus, size, expose, and `WM_DELETE_WINDOW` when SDL2 says quit |
| keyboard | the keycode is SDL2's scancode plus 8; the text comes with `Xutf8LookupString`. Text from the system's on-screen keyboard has keycode 0 |
| cursor | hidden or shown. A cursor made from a bitmap counts as hidden, which is what games use one for |
| Vulkan | the program sees `VK_KHR_xlib_surface` where the driver has `VK_EXT_headless_surface` |

Vulkan's `vkCreateInstance`, `vkGetInstanceProcAddr` and `vkEnumerateInstanceExtensionProperties` go through it with
the linker's `--wrap`. The options are passed as libraries, because CMake does not pass link options on through a
static library's `PRIVATE` dependency.

## What is not

- More than one window at a time, child windows, selections and the clipboard, and drawing with X.
- XInput2, XRandR, Xinerama, XKB, GLX, and EGL on an X11 window. GLFW needs some of these.
- Input methods: `XCreateIC` gives something that is not null.
- Controllers.
- A second thread that takes events.

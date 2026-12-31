---
id: doc-44
title: 'libGL: desktop OpenGL''s functions by name'
type: guide
created_date: '2026-12-31 17:10'
---
A program for a desktop calls `glBegin` and links `-lGL`. Mesa's archives have the names of OpenGL ES only, because Mesa
makes a `libGL` for X11's GLX alone. Its driver has the rest, and `eglGetProcAddress` finds it.

The portlib `libgl` fills the gap. `runtime/libgl/gen.py` reads Mesa's `GL/gl.h` and `GL/glext.h` and writes a function for each
of the 2984 commands. A function looks its command up once, at the first call, and passes the call on. A command that Mesa does
not have ends the program with its name in the log. `runtime/vkloader` does the same for Vulkan (doc-12).

## Using it

| build system | what to write |
|---|---|
| CMake | `find_package(OpenGL REQUIRED)`, `OpenGL::GL`. CMake's own module finds `libGL.a`. |
| pkg-config | `gl` |
| a makefile | `-lGL`, and Mesa as before |

`libGL.a` has only the names. Mesa comes with what opens the window: `SDL2::SDL2`, `OrbisMesa::GL` or `pkg-config sdl2`. For the
functions that are newer than OpenGL 1.3 a program defines `GL_GLEXT_PROTOTYPES`, as on Linux.

- **The functions are weak.** `libGLESv2.a` has 358 of the names too, and a program may link both.
- **A module (`.prx`) links it without Mesa** and uses the program's: `libGL` asks for `eglGetProcAddress` with
  `dlsym(RTLD_DEFAULT, …)`. The program must export that function (`orbis-elf build --export eglGetProcAddress`), as RetroArch does.
- There is no GLU and no GLX.

`examples/opengl` draws with OpenGL 2.1: a lit cube with `glBegin`, and a triangle with a GLSL 1.20 program.

// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The search for a command of OpenGL. The functions with the commands' names are written by gen.py. doc-44.
#include "libgl.h"

#include <EGL/egl.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

#if defined(__PROSPERO__)
#include <prospero/libkernel.h>
#elif defined(__ORBIS__)
#include <orbis/libkernel.h>
#endif

// Mesa is in the program. A module has only the name, and finds it there.
#pragma weak eglGetProcAddress

void (*orbsdk_gl_require(const char *name))(void)
{
  static __typeof__(eglGetProcAddress) *find;
  if(!find)
    find = eglGetProcAddress ? eglGetProcAddress : (__typeof__(find))dlsym(RTLD_DEFAULT, "eglGetProcAddress");
  void (*function)(void) = find ? find(name) : NULL;
  if(!function) {
    char line[128];
    snprintf(line, sizeof(line), find ? "libGL: Mesa has no %s\n" : "libGL: the program does not export eglGetProcAddress, for %s\n", name);
#if defined(__ORBSDK__)
    sceKernelDebugOutText(0, line);   // a program may have closed or redirected its stderr
#else
    fputs(line, stderr);
#endif
    abort();
    }
  return function;
}

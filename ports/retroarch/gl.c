// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The one function of desktop OpenGL that RetroArch calls by name; the SDK has no libGL yet (orb-misc.25).
#include <EGL/egl.h>
#include <GL/gl.h>

void glPolygonMode(GLenum face, GLenum mode)
{
	static void (*function)(GLenum, GLenum);
	if (!function)
		function = (void (*)(GLenum, GLenum))eglGetProcAddress("glPolygonMode");
	if (function)
		function(face, mode);
}

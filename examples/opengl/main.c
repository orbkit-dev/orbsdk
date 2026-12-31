/*
 * Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * A turning cube with fixed-function lighting, and in front of it a triangle from a GLSL 1.20 program. A button of the
 * pad ends it, and so do sixty seconds.
 */
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include <GL/glext.h>
#include <SDL.h>

static GLuint compile(GLenum kind, const char *text)
{
	GLuint shader = glCreateShader(kind);
	GLint  good = 0;

	glShaderSource(shader, 1, &text, NULL);
	glCompileShader(shader);
	glGetShaderiv(shader, GL_COMPILE_STATUS, &good);
	if (!good) {
		char log[256];
		glGetShaderInfoLog(shader, sizeof log, NULL, log);
		SDL_Log("[opengl] shader: %s", log);
	}
	return shader;
}

static GLuint make_program(void)
{
	GLuint program = glCreateProgram();

	glAttachShader(program, compile(GL_VERTEX_SHADER,
		"#version 120\nvarying vec4 c; void main() { c = gl_Color; gl_Position = gl_Vertex; }"));
	glAttachShader(program, compile(GL_FRAGMENT_SHADER,
		"#version 120\nvarying vec4 c; uniform float light; void main() { gl_FragColor = vec4(c.rgb * light, 1.0); }"));
	glLinkProgram(program);
	return program;
}

static void cube(float angle)
{
	static const GLfloat normal[6][3] = {{0,0,1}, {0,0,-1}, {1,0,0}, {-1,0,0}, {0,1,0}, {0,-1,0}};
	static const GLfloat light[4] = {2, 3, 4, 0};

	glMatrixMode(GL_PROJECTION);
	glLoadIdentity();
	glFrustum(-1.6, 1.6, -0.9, 0.9, 2, 20);
	glMatrixMode(GL_MODELVIEW);
	glLoadIdentity();
	glLightfv(GL_LIGHT0, GL_POSITION, light);
	glTranslatef(1.5f, 0, -6);
	glRotatef(angle, 0.4f, 1, 0.2f);
	glEnable(GL_LIGHTING);
	glEnable(GL_LIGHT0);
	glEnable(GL_COLOR_MATERIAL);
	glEnable(GL_DEPTH_TEST);
	glBegin(GL_QUADS);
	for (int side = 0; side < 6; ++side) {
		const GLfloat *n = normal[side];
		/* Two directions along the side; their product is its normal, so the corners go around it. */
		const GLfloat u[3] = {n[1], n[2], n[0]}, v[3] = {n[2], n[0], n[1]};
		static const int corner[4][2] = {{-1,-1}, {1,-1}, {1,1}, {-1,1}};

		glColor3f(0.4f + 0.6f * SDL_fabsf(n[0]), 0.4f + 0.6f * SDL_fabsf(n[1]), 0.4f + 0.6f * SDL_fabsf(n[2]));
		glNormal3fv(n);
		for (int i = 0; i < 4; ++i) {
			GLfloat at[3];
			for (int k = 0; k < 3; ++k)
				at[k] = n[k] + (float)corner[i][0] * u[k] + (float)corner[i][1] * v[k];
			glVertex3fv(at);
		}
	}
	glEnd();
	glDisable(GL_DEPTH_TEST);
	glDisable(GL_LIGHTING);
}

static void triangle(GLuint program, float light)
{
	glUseProgram(program);
	glUniform1f(glGetUniformLocation(program, "light"), light);
	glBegin(GL_TRIANGLES);
	glColor3f(1, 0, 0); glVertex2f(-0.9f, -0.6f);
	glColor3f(0, 1, 0); glVertex2f(-0.1f, -0.6f);
	glColor3f(0, 0, 1); glVertex2f(-0.5f, 0.6f);
	glEnd();
	glUseProgram(0);
}

int main(int argc, char **argv)
{
	SDL_Window   *window;
	SDL_GLContext context;
	GLuint        program;
	Uint32        start, frames = 0;
	SDL_bool      run = SDL_TRUE;

	(void)argc; (void)argv;
	if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER) != 0) {
		SDL_Log("[opengl] SDL_Init: %s", SDL_GetError());
		return 1;
	}
	for (int i = 0; i < SDL_NumJoysticks(); ++i)
		SDL_GameControllerOpen(i);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 2);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 1);
	SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
	window = SDL_CreateWindow("OpenGL", 0, 0, 1920, 1080, SDL_WINDOW_OPENGL);
	context = window ? SDL_GL_CreateContext(window) : NULL;
	if (!context) {
		SDL_Log("[opengl] no context: %s", SDL_GetError());
		return 1;
	}
	SDL_Log("[opengl] %s, %s", (const char *)glGetString(GL_VERSION), (const char *)glGetString(GL_RENDERER));
	program = make_program();

	start = SDL_GetTicks();
	while (run && SDL_GetTicks() - start < 60000) {
		const float seconds = (float)(SDL_GetTicks() - start) / 1000.0f;
		SDL_Event event;

		while (SDL_PollEvent(&event))
			if (event.type == SDL_QUIT || event.type == SDL_CONTROLLERBUTTONDOWN)
				run = SDL_FALSE;
		glClearColor(0.05f, 0.08f, 0.15f, 1);
		glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
		cube(seconds * 40);
		triangle(program, 0.7f + 0.3f * SDL_sinf(seconds * 2));
		SDL_GL_SwapWindow(window);
		if (++frames == 300)
			SDL_Log("[opengl] 300 frames in %u ms, error 0x%x", (unsigned)(SDL_GetTicks() - start), (unsigned)glGetError());
	}
	SDL_Log("[opengl] end after %u frames, error 0x%x", (unsigned)frames, (unsigned)glGetError());
	SDL_GL_DeleteContext(context);
	SDL_DestroyWindow(window);
	SDL_Quit();
	return 0;
}

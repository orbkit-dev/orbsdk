/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The modules that a package must have in sce_module/. The loader stops a title that does not have them; what a program
 * uses is linked into it, so they do nothing. A module named libc must not export anything: a system module that imports
 * fopen or stat from libc would get FreeBSD's. See doc-12.
 *
 * The line in the log is also the one import that a module needs to have a PLTGOT, which orbis-elf requires.
 */
#ifndef ORBSDK_SCE_MODULE_NAME
#error "build.sh defines ORBSDK_SCE_MODULE_NAME"
#endif

extern int sceKernelDebugOutText(int channel, const char *text);

int module_start(unsigned long argc, const void *argv);
int module_stop(unsigned long argc, const void *argv);

int
module_start(unsigned long argc, const void *argv)
{
	(void)argc;
	(void)argv;
	sceKernelDebugOutText(0, "orbsdk: sce_module/" ORBSDK_SCE_MODULE_NAME
	    ".prx loaded (orbsdk's own, implementing nothing)\n");
	return 0;
}

int
module_stop(unsigned long argc, const void *argv)
{
	(void)argc;
	(void)argv;
	return 0;
}

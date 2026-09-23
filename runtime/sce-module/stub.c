/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The modules a package must ship in sce_module/, built from this one source: the name comes from
 * ORBSDK_SCE_MODULE_NAME and nothing else differs. They implement nothing on purpose. ORB-79.4, doc-12.
 *
 * WHY A PACKAGE NEEDS THEM, measured on the console. A package staged without sce_module/ dies about a
 * millisecond after EXEC, before the crt prints anything:
 *
 *     [Sysmodule(837) 959] Loading /app0/sce_module/libSceFios2.prx fails (0x80020002)
 *     exception: 0xa0020102 (PRX_SCE_MODULE_LOAD_ERROR)
 *
 * 0x80020002 is ENOENT. Nothing this SDK builds imports either name - orbis-elf dump finds neither
 * libc nor libSceFios2 in any DT_NEEDED - so the request does not come from us.
 *
 * ⚠ AND IT IS UNCONDITIONAL. The first explanation offered here was that Sony's libc.sprx gets loaded
 * as a fallback when /app0/sce_module/libc.prx is absent, and that libc.sprx DT_NEEDEDs
 * libSceFios2.prx - which it does, uniquely among nine system modules read off the console (doc-4
 * rule 5). That was a true fact and the wrong cause. Measured 2026-09-23 with two packages that shipped
 * libc.prx and no Fios2, one carrying the SDK's stub and one carrying this file's: BOTH failed on
 * libSceFios2 exactly as the empty directory did. So the Fios2 request does not depend on libc.prx at
 * all, and where it comes from is NOT ESTABLISHED. What is established is that the file must be there.
 *
 * So this file's job is to occupy a name the loader insists on and to import as little as possible.
 * orbsdk programs link FreeBSD's libc statically (ORB-18, ORB-58) and want nothing from a module libc,
 * nor from Fios2.
 *
 * ⚠ AND THAT IS WHY IT MUST NOT GROW AN IMPLEMENTATION. A module named `libc` publishing a library
 * named `libc` gives every symbol in it the NID Sony's libc has for the same name - a NID is computed
 * from name#library#module, so ours would collide by construction - and a system module importing
 * `fopen` or `stat` from module `libc` would bind to FreeBSD's implementation and receive FreeBSD's
 * FILE and FreeBSD's struct stat. decision-3's twelve boundary structs exist because those layouts
 * differ. Exporting nothing is not laziness here; it is the only safe content. A shared runtime for the
 * process, if one is ever wanted, goes out under orbsdk's own module name (ORB-80).
 *
 * Provenance, for the licence question this task exists to answer: nothing here is derived from the
 * OpenOrbis toolchain's src/modules/libc/ or src/modules/libSceFios2/. That source was not read. What was used is the module
 * contract orbsdk already documents and already produces (doc-15, runtime/crt/crtlib.o,
 * tests/g1-smoke's g1mod) and behaviour read off the SDK's built .prx with orbis-elf dump - a
 * measurement of working output, which CLAUDE.md's clean-room rule allows as a fact.
 */

/* ⚠ THE ONE IMPORT IS DELIBERATE, AND IT IS ALSO THE ONLY WAY TO KNOW THIS FILE RAN.
 *
 * A module that imports nothing gets no PLT and no GOT from lld, and orbis-elf then refuses it with
 * "no DT_PLTGOT" - the SCE dynamic ladder carries DT_SCE_PLTGOT as a vaddr and there is nothing to
 * point it at. The SDK's own stub has a PLTGOT, so a .prx plainly can, and the tool could be relaxed
 * instead; that would mean inventing a value the loader may or may not read, on no evidence.
 *
 * One import from libkernel solves it honestly, and paying for the GOT with a line on the log turns a
 * linker constraint into the measurement this module needs anyway: klog says whether OUR libc loaded
 * or whether the loader fell back to Sony's. Those two cases are otherwise indistinguishable from
 * outside, and telling them apart is the whole question ORB-79.4 asks the console.
 *
 * sceKernelDebugOutText is the narrowest choice: libkernel is already in every image's DT_NEEDED, the
 * call is the same one liborbis's logging uses (doc-4: stdout is klog), and it brings no allocator, no
 * locale and no FILE with it. */
#ifndef ORBSDK_SCE_MODULE_NAME
#error "build.sh must define ORBSDK_SCE_MODULE_NAME; the module's name is the whole point of the file"
#endif

extern int sceKernelDebugOutText(int channel, const char *text);

int module_start(unsigned long argc, const void *argv);
int module_stop(unsigned long argc, const void *argv);

int
module_start(unsigned long argc, const void *argv)
{
	(void)argc;
	(void)argv;
	/* Channel 0 is stdout. No formatting, no length prefix: this must not need a libc. */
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

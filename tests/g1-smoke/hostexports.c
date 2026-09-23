/* What the eboot publishes to a module: the subject of ORB-26's sixth criterion.
 *
 * An executable carried no export library at all until ORB-26, so nothing a .prx imported could ever
 * bind to the program that loaded it (doc-22 section 4). These two symbols are the smallest probe of
 * whether the loader will now do it, and there are two of them because a function and a data object
 * bind through different relocations in the importing module — R_X86_64_JUMP_SLOT through the PLT for
 * the call, R_X86_64_GLOB_DAT through the GOT for the read — so one working says nothing about the
 * other.
 *
 * The values are magic numbers on purpose. An unbound import is far more likely to read as zero, as a
 * wild pointer or as a crash than as 0x5a5a00 + a + b, so klog can tell a bound symbol from an
 * unbound one without knowing anything else. eboot-exports.txt is the published list.
 *
 * SPDX-License-Identifier: MIT
 */

/* ⚠ Not static and not referenced anywhere in the eboot. Nothing keeps them alive but the fact that
 * this translation unit is named on the link line as an object file, so lld cannot drop it. The
 * export list also names them, and orbis-elf refuses a name the image does not define — so a link
 * change that lost them fails the build rather than the console run. */

int orbis_probe_host_datum = 0x0badf00d;

int orbis_probe_host_add(int a, int b)
{
	return 0x5a5a00 + a + b;
}

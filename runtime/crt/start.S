/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The executable's entry point, ELF e_entry. The loader calls it as FreeBSD's rtld calls amd64
 * _start (after FreeBSD lib/csu/amd64/crt1_s.S): %rdi = ap (argc, then argv), %rsi = the rtld's
 * cleanup function. ORB-36; see doc-19.
 */
	.text
	.p2align 4
	.globl	_start
	.type	_start, @function
_start:
	.cfi_startproc
	.cfi_undefined %rip		/* terminate the call chain for unwinders */
	xorl	%ebp, %ebp
	andq	$-16, %rsp		/* the ABI's alignment, whatever the loader left */
	callq	__orbsdk_start		/* (ap, cleanup) pass through untouched; never returns */
	ud2
	.cfi_endproc
	.size	_start, . - _start

	.section .note.GNU-stack,"",@progbits

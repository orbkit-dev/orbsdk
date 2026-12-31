/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Linker script for PlayStation 5 executables (-pie) and modules (-shared -Bsymbolic), for ld.lld. The
 * sections are orbis.ld's; the segments are the ones every system image of firmware 13.60 has: execute-only
 * text, read-only data, RELRO, read-write data, and the dynamic tables in a segment without permissions.
 * ORB-100; see doc-31.
 *
 * The tables are last in the file, so the post-link step can replace that segment and move nothing else.
 */
OUTPUT_FORMAT("elf64-x86-64")
OUTPUT_ARCH(i386:x86-64)
ENTRY(_start)

PHDRS
{
  text    PT_LOAD FLAGS(1);
  rodata  PT_LOAD FLAGS(4);
  eh      PT_GNU_EH_FRAME FLAGS(4);
  relro   PT_LOAD FLAGS(6);
  gnurelro PT_GNU_RELRO FLAGS(4);
  tls     PT_TLS FLAGS(4);
  data    PT_LOAD FLAGS(6);
  tables  PT_LOAD FLAGS(0);
  dynamic PT_DYNAMIC FLAGS(6);
}

SECTIONS
{
  . = 0;

  /* --- code ----------------------------------------------------------------------------------- */
  .text : ALIGN(0x4000)
  {
    *(.text.unlikely .text.*_unlikely .text.unlikely.*)
    *(.text.exit .text.exit.*)
    *(.text.startup .text.startup.*)
    *(.text.hot .text.hot.*)
    *(.text .text.*)
  } :text
  .init : { KEEP(*(SORT_NONE(.init))) }
  .fini : { KEEP(*(SORT_NONE(.fini))) }
  /* libc++ finds its overridable functions between __start___lcxx_override and __stop___lcxx_override. */
  __lcxx_override : { KEEP(*(__lcxx_override)) }
  .plt : { *(.plt) *(.iplt) }

  /* --- read-only data ------------------------------------------------------------------------- */
  /* The page starts with a statement, not a section: an empty section would take its alignment with it. */
  . = ALIGN(0x4000);
  .rodata : { *(.rodata .rodata.*) } :rodata
  /* libunwind is built without dl_iterate_phdr and finds unwind tables by these four symbols. */
  .eh_frame_hdr :
  {
    PROVIDE_HIDDEN(__eh_frame_hdr_start = .);
    *(.eh_frame_hdr)
    PROVIDE_HIDDEN(__eh_frame_hdr_end = .);
  } :rodata :eh
  .eh_frame :
  {
    PROVIDE_HIDDEN(__eh_frame_start = .);
    KEEP(*(.eh_frame))
    PROVIDE_HIDDEN(__eh_frame_end = .);
  } :rodata
  .gcc_except_table : { *(.gcc_except_table .gcc_except_table.*) } :rodata

  /* --- RELRO: written by relocation, then read-only. The parameters are in it, unlike the PS4's. -- */
  . = ALIGN(0x4000);
  .data.rel.ro : { *(.data.rel.ro.local .data.rel.ro.local.*) *(.data.rel.ro .data.rel.ro.*) } :relro :gnurelro
  .preinit_array :
  {
    PROVIDE_HIDDEN(__preinit_array_start = .);
    KEEP(*(.preinit_array))
    PROVIDE_HIDDEN(__preinit_array_end = .);
  }
  /* Prioritised constructors first, in priority order, then the rest. A constructor declared with
   * init_priority(N) is in .init_array.N; libc++'s std::cout is one (doc-9). */
  .init_array :
  {
    PROVIDE_HIDDEN(__init_array_start = .);
    KEEP(*(SORT_BY_INIT_PRIORITY(.init_array.*) SORT_BY_INIT_PRIORITY(.ctors.*)))
    KEEP(*(.init_array .ctors))
    PROVIDE_HIDDEN(__init_array_end = .);
  }
  .fini_array :
  {
    PROVIDE_HIDDEN(__fini_array_start = .);
    KEEP(*(SORT_BY_INIT_PRIORITY(.fini_array.*) SORT_BY_INIT_PRIORITY(.dtors.*)))
    KEEP(*(.fini_array .dtors))
    PROVIDE_HIDDEN(__fini_array_end = .);
  }
  .data.sce_process_param : { KEEP(*(.data.sce_process_param)) }
  .data.sce_module_param  : { KEEP(*(.data.sce_module_param)) }
  .got     : { *(.got) *(.igot) }
  .got.plt : { *(.got.plt) *(.igot.plt) }
  /* 32 is what the PS4's loader needs (doc-19); the PS5's is not measured (P3). */
  .tdata : ALIGN(32) {
    PROVIDE_HIDDEN(__orbsdk_tls_start = .);      /* for a module's own copy, decision-37 */
    *(.tdata .tdata.*)
    PROVIDE_HIDDEN(__orbsdk_tls_image_end = .);
  } :relro :gnurelro :tls
  .tbss  : { *(.tbss .tbss.*) *(.tcommon) PROVIDE_HIDDEN(__orbsdk_tls_end = .); } :relro :gnurelro :tls
  /* The segment ends on a page, and the file does not grow for it. */
  .relro_end (NOLOAD) : { . = ALIGN(0x4000); } :relro :gnurelro

  /* --- read-write data ------------------------------------------------------------------------ */
  . = ALIGN(0x4000);
  .data : { *(.data .data.*) } :data
  .bss :
  {
    *(.dynbss)
    *(.bss .bss.*)
    *(COMMON)
  } :data
  _end = .;
  PROVIDE(end = .);

  /* --- the tables, in the order system images have them --------------------------------------- */
  .dynstr   : ALIGN(8) { *(.dynstr) } :tables
  .dynsym   : { *(.dynsym) }
  .rela.plt : { *(.rela.plt) *(.rela.iplt) }
  .rela.dyn : { *(.rela.init) *(.rela.text .rela.text.*) *(.rela.rodata .rela.rodata.*) *(.rela.data .rela.data.*) *(.rela.got) *(.rela.bss .rela.bss.*) *(.rela.dyn) }
  .hash     : { *(.hash) }
  .gnu.hash : { *(.gnu.hash) }
  .interp   : { *(.interp) }
  .dynamic  : { *(.dynamic) } :tables :dynamic
}

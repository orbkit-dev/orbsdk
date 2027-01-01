/* Copyright (c) 2027 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The libxml2.so.2 that LLVM's ld.lld for Linux asks for, where the system has only a newer one. ld.lld calls it for the
 * manifests of Windows programs and for nothing else, so each function here stops the program. See doc-54. */
#define LLD_NEVER_CALLS(name) void name(void) { __builtin_trap(); }

LLD_NEVER_CALLS(xmlAddChild)
LLD_NEVER_CALLS(xmlCopyNamespace)
LLD_NEVER_CALLS(xmlDocDumpFormatMemoryEnc)
LLD_NEVER_CALLS(xmlDocGetRootElement)
LLD_NEVER_CALLS(xmlDocSetRootElement)
LLD_NEVER_CALLS(xmlFreeDoc)
LLD_NEVER_CALLS(xmlFreeNode)
LLD_NEVER_CALLS(xmlFreeNs)
LLD_NEVER_CALLS(xmlNewDoc)
LLD_NEVER_CALLS(xmlNewNs)
LLD_NEVER_CALLS(xmlNewProp)
LLD_NEVER_CALLS(xmlReadMemory)
LLD_NEVER_CALLS(xmlSetGenericErrorFunc)
LLD_NEVER_CALLS(xmlStrdup)
LLD_NEVER_CALLS(xmlUnlinkNode)

static void no_memory_is_ours(void *memory) { (void)memory; __builtin_trap(); }
void (*xmlFree)(void *) = no_memory_is_ours;

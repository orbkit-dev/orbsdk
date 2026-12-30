// Resolution, and the entry points that cannot be generated: they are called before an instance
// exists, so there is no handle to resolve them through.
//
// SPDX-License-Identifier: MIT

#include "vkloader.h"

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__PROSPERO__)
#include <prospero/libkernel.h>
#elif defined(__ORBIS__)
#include <orbis/libkernel.h>
#endif

// The instances that are alive. The driver is static, so an entry point resolved through one works for all.
static VkInstance g_live[16];

/* ⚠ A FILE TOO, BECAUSE klog IS NOT WHERE THIS PROJECT READS. vkl_missing aborts, and until now it said so only
 * through sceKernelDebugOutText - so a run that died on a missing entry point looked, in every log this project
 * actually collects, exactly like a run that died anywhere else. That cost a round of suspicion aimed at Mesa's
 * WSI while the loader was never ruled out.
 *
 * Appended rather than truncated: the driver and the title own their own files, and this one has to survive
 * whatever order they are opened in. */
static FILE *
vkl_file(void)
{
  static FILE *f;
  static bool  tried;
  if(!tried) {
    tried = true;
    f = fopen("/data/tempest-vkloader.log", "w");
    }
  return f;
}

static void
vkl_log(const char *fmt, const char *a)
{
  char line[256];
  snprintf(line, sizeof(line), fmt, a);
  FILE *const lf = vkl_file();
  if(lf != NULL) {
    fprintf(lf, "%s\n", line);
    fflush(lf);
    }
#if defined(__ORBSDK__)
  // ⚠ THE DEBUG LOG, NOT stdout. A statically linked eboot's stdout goes nowhere unless the title redirected
  // it, and a loader runs before a title has decided anything. sceKernelDebugOutText is the one channel that
  // works from the first instruction.
  sceKernelDebugOutText(0, line);
  sceKernelDebugOutText(0, "\n");
#else
  fputs(line, stderr);
  fputc('\n', stderr);
#endif
}

void
vkl_missing(const char *name)
{
  vkl_log("vkloader: FATAL - %s is not implemented by this driver", name);
  // ⚠ TRAP RATHER THAN RETURN. Returning would let the caller read an uninitialised out-parameter and blame
  // the next thing to touch it; abort() names this file in the backtrace. Nothing about the run is salvageable
  // once the engine calls an entry point the driver does not have.
  abort();
}

PFN_vkVoidFunction
vkl_resolve(const char *name)
{
  VkInstance instance = VK_NULL_HANDLE;
  for(size_t i = 0; i < sizeof(g_live)/sizeof(g_live[0]) && instance == VK_NULL_HANDLE; ++i)
    instance = g_live[i];
  PFN_vkVoidFunction p = vk_icdGetInstanceProcAddr(instance, name);
  if(p == NULL)
    vkl_log("vkloader: %s unresolved - the driver does not export it", name);
  return p;
}

// ---------------------------------------------------------------- the global entry points
//
// These are hand-written because the generator cannot help with them: they are the ones the ICD answers
// with a NULL instance, they are called BEFORE any instance exists, and vkCreateInstance additionally has to
// record the handle every later resolve depends on, which vkDestroyInstance takes back. Everything else is in vkthunks.c and is generated.

VKAPI_ATTR VkResult VKAPI_CALL
vkCreateInstance(const VkInstanceCreateInfo *pCreateInfo, const VkAllocationCallbacks *pAllocator,
                 VkInstance *pInstance)
{
  PFN_vkCreateInstance pfn = (PFN_vkCreateInstance)vk_icdGetInstanceProcAddr(NULL, "vkCreateInstance");
  if(pfn == NULL) {
    vkl_log("vkloader: FATAL - the ICD does not answer %s with a NULL instance", "vkCreateInstance");
    abort();
    }

  const VkResult r = pfn(pCreateInfo, pAllocator, pInstance);
  if(r != VK_SUCCESS)
    return r;

  size_t i = 0;
  while(i < sizeof(g_live)/sizeof(g_live[0]) && g_live[i] != VK_NULL_HANDLE)
    ++i;
  if(i < sizeof(g_live)/sizeof(g_live[0]))
    g_live[i] = *pInstance;
  else
    vkl_log("vkloader: %s: too many instances; this one is not used to resolve", "vkCreateInstance");
  return r;
}

VKAPI_ATTR void VKAPI_CALL
vkDestroyInstance(VkInstance instance, const VkAllocationCallbacks *pAllocator)
{
  if(instance == VK_NULL_HANDLE)
    return;
  PFN_vkDestroyInstance pfn = (PFN_vkDestroyInstance)vk_icdGetInstanceProcAddr(instance, "vkDestroyInstance");
  if(pfn == NULL)
    vkl_missing("vkDestroyInstance");
  for(size_t i = 0; i < sizeof(g_live)/sizeof(g_live[0]); ++i)
    if(g_live[i] == instance)
      g_live[i] = VK_NULL_HANDLE;
  pfn(instance, pAllocator);
}

VKAPI_ATTR VkResult VKAPI_CALL
vkEnumerateInstanceExtensionProperties(const char *pLayerName, uint32_t *pPropertyCount,
                                       VkExtensionProperties *pProperties)
{
  PFN_vkEnumerateInstanceExtensionProperties pfn =
    (PFN_vkEnumerateInstanceExtensionProperties)vk_icdGetInstanceProcAddr(
      NULL, "vkEnumerateInstanceExtensionProperties");
  if(pfn == NULL)
    vkl_missing("vkEnumerateInstanceExtensionProperties");
  return pfn(pLayerName, pPropertyCount, pProperties);
}

VKAPI_ATTR VkResult VKAPI_CALL
vkEnumerateInstanceLayerProperties(uint32_t *pPropertyCount, VkLayerProperties *pProperties)
{
  // ⚠ ANSWERED HERE, NOT FORWARDED. Layers are the loader's mechanism and there is no loader, so the honest
  // answer is "none" - which is also what the engine wants to hear: vulkanapi.cpp only asks in order to decide
  // whether validation is available. An ICD is not required to implement this at all.
  (void)pProperties;
  if(pPropertyCount != NULL)
    *pPropertyCount = 0;
  return VK_SUCCESS;
}

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL
vkGetInstanceProcAddr(VkInstance instance, const char *pName)
{
  // Straight through: this IS the ICD's own entry point, and the engine calls it directly for extension
  // functions (vdevice.cpp:285,538-539, vpoolcache.cpp:28). Answering from our own table instead would add a
  // second source of truth for no gain.
  return vk_icdGetInstanceProcAddr(instance, pName);
}

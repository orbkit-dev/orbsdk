// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a Vulkan loader does before a program has a device, and the search for every other command. doc-12.
#include "vkloader.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__PROSPERO__)
#include <prospero/libkernel.h>
#elif defined(__ORBIS__)
#include <orbis/libkernel.h>
#endif

#define COUNT(a) (sizeof(a)/sizeof((a)[0]))

// The instances that are alive. The driver is static, so a function found through one works for all.
static VkInstance g_live[16];

static void
say(const char *format, const char *name)
{
  char line[256];
  snprintf(line, sizeof(line), format, name);
#if defined(__ORBSDK__)
  sceKernelDebugOutText(0, line);   // a program may have closed or redirected its stderr
#else
  fputs(line, stderr);
#endif
}

static PFN_vkVoidFunction
require(VkInstance instance, const char *name)
{
  const PFN_vkVoidFunction p = vk_icdGetInstanceProcAddr(instance, name);
  if(p == NULL) {
    say("vkloader: the driver has no %s, or the program did not enable its extension\n", name);
    abort();
    }
  return p;
}

PFN_vkVoidFunction
vkl_require(const char *name)
{
  VkInstance instance = VK_NULL_HANDLE;
  for(size_t i = 0; i < COUNT(g_live) && instance == VK_NULL_HANDLE; ++i)
    instance = g_live[i];
  return require(instance, name);
}

VKAPI_ATTR VkResult VKAPI_CALL
vkCreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *allocator, VkInstance *instance)
{
  const VkResult r = ((PFN_vkCreateInstance)require(VK_NULL_HANDLE, "vkCreateInstance"))(info, allocator, instance);
  if(r != VK_SUCCESS)
    return r;
  for(size_t i = 0; i < COUNT(g_live); ++i)
    if(g_live[i] == VK_NULL_HANDLE) {
      g_live[i] = *instance;
      return r;
      }
  say("vkloader: %s: more than 16 instances; commands are not looked up through this one\n", "vkCreateInstance");
  return r;
}

VKAPI_ATTR void VKAPI_CALL
vkDestroyInstance(VkInstance instance, const VkAllocationCallbacks *allocator)
{
  if(instance == VK_NULL_HANDLE)
    return;
  const PFN_vkDestroyInstance destroy = (PFN_vkDestroyInstance)require(instance, "vkDestroyInstance");
  for(size_t i = 0; i < COUNT(g_live); ++i)
    if(g_live[i] == instance)
      g_live[i] = VK_NULL_HANDLE;
  destroy(instance, allocator);
}

VKAPI_ATTR VkResult VKAPI_CALL
vkEnumerateInstanceExtensionProperties(const char *layer, uint32_t *count, VkExtensionProperties *properties)
{
  return ((PFN_vkEnumerateInstanceExtensionProperties)
    require(VK_NULL_HANDLE, "vkEnumerateInstanceExtensionProperties"))(layer, count, properties);
}

// Layers are a loader's, and there are none.
VKAPI_ATTR VkResult VKAPI_CALL
vkEnumerateInstanceLayerProperties(uint32_t *count, VkLayerProperties *properties)
{
  (void)properties;
  *count = 0;
  return VK_SUCCESS;
}

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL
vkGetInstanceProcAddr(VkInstance instance, const char *name)
{
  // The driver has these too, and an instance that is made there would not be in g_live.
  static const struct {
    const char        *name;
    PFN_vkVoidFunction function;
    } own[] = {
    {"vkCreateInstance",                       (PFN_vkVoidFunction)vkCreateInstance},
    {"vkDestroyInstance",                      (PFN_vkVoidFunction)vkDestroyInstance},
    {"vkEnumerateInstanceExtensionProperties", (PFN_vkVoidFunction)vkEnumerateInstanceExtensionProperties},
    {"vkEnumerateInstanceLayerProperties",     (PFN_vkVoidFunction)vkEnumerateInstanceLayerProperties},
    {"vkGetInstanceProcAddr",                  (PFN_vkVoidFunction)vkGetInstanceProcAddr},
    };
  for(size_t i = 0; i < COUNT(own); ++i)
    if(strcmp(name, own[i].name) == 0)
      return own[i].function;
  return vk_icdGetInstanceProcAddr(instance, name);
}

// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The loader never asks the driver about an instance that is destroyed. The driver here is a mock.
#include <vulkan/vulkan.h>

#include <stdio.h>
#include <string.h>

static int alive[8], made, bad;

static VKAPI_ATTR VkResult VKAPI_CALL create(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *a, VkInstance *out)
{
  (void)info, (void)a;
  alive[++made] = 1;
  *out = (VkInstance)(size_t)made;
  return VK_SUCCESS;
}
static VKAPI_ATTR void VKAPI_CALL destroy(VkInstance i, const VkAllocationCallbacks *a) { (void)a; alive[(size_t)i] = 0; }
static VKAPI_ATTR VkResult VKAPI_CALL devices(VkInstance i, uint32_t *n, VkPhysicalDevice *d) { (void)i, (void)d; *n = 0; return VK_SUCCESS; }
static VKAPI_ATTR void VKAPI_CALL properties(VkPhysicalDevice d, VkPhysicalDeviceProperties *p) { (void)d, (void)p; }

PFN_vkVoidFunction vk_icdGetInstanceProcAddr(VkInstance i, const char *name)
{
  if (i && !alive[(size_t)i]) {
    printf("FAIL     asked for %s with destroyed instance %zu\n", name, (size_t)i);
    ++bad;
  }
  if (!strcmp(name, "vkCreateInstance")) return (PFN_vkVoidFunction)create;
  if (!i) return NULL;
  if (!strcmp(name, "vkDestroyInstance")) return (PFN_vkVoidFunction)destroy;
  if (!strcmp(name, "vkEnumeratePhysicalDevices")) return (PFN_vkVoidFunction)devices;
  if (!strcmp(name, "vkGetPhysicalDeviceProperties")) return (PFN_vkVoidFunction)properties;
  return NULL;
}

int main(void)
{
  const VkInstanceCreateInfo info = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO };
  VkPhysicalDeviceProperties p;
  VkInstance a, b, c;
  uint32_t n = 0;
  vkCreateInstance(&info, NULL, &a);
  vkDestroyInstance(a, NULL);
  vkCreateInstance(&info, NULL, &b);
  vkEnumeratePhysicalDevices(b, &n, NULL);   // resolved after the first instance is gone
  vkCreateInstance(&info, NULL, &c);
  vkDestroyInstance(b, NULL);
  vkGetPhysicalDeviceProperties(NULL, &p);   // and after the older of two
  vkDestroyInstance(c, NULL);
  return bad != 0;
}

// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Vulkan's commands over the driver that is linked into the program: the consoles have no Vulkan loader (doc-12). A
// program includes <vulkan/vulkan.h> as everywhere; this header is for vkloader.c and for what gen.py writes.
#pragma once

#include <vulkan/vulkan.h>

// The driver's only entry point.
PFN_vkVoidFunction vk_icdGetInstanceProcAddr(VkInstance instance, const char *name);

// The driver's function for a command. Ends the program with the command's name in the log if there is none.
PFN_vkVoidFunction vkl_require(const char *name);

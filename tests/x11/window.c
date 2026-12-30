/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The window code of a small Linux program. */
#include <X11/Xcursor/Xcursor.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#define VK_USE_PLATFORM_XLIB_KHR
#include <vulkan/vulkan.h>

int window(void)
{
    const char *extensions[] = { VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_XLIB_SURFACE_EXTENSION_NAME };
    VkInstanceCreateInfo info = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .enabledExtensionCount = 2,
                                  .ppEnabledExtensionNames = extensions };
    VkXlibSurfaceCreateInfoKHR surface = { .sType = VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR };
    Display *dpy = XOpenDisplay(NULL);
    XSetWindowAttributes a = { .event_mask = KeyPressMask };
    VkInstance instance;
    VkSurfaceKHR out;
    uint32_t count = 0;
    XEvent e;

    if (!dpy)
        return 1;
    surface.dpy = dpy;
    surface.window = XCreateWindow(dpy, DefaultRootWindow(dpy), 0, 0, 1280, 720, 0, DefaultDepth(dpy, DefaultScreen(dpy)),
                                   InputOutput, DefaultVisual(dpy, DefaultScreen(dpy)), CWEventMask, &a);
    XDefineCursor(dpy, surface.window, XcursorLibraryLoadCursor(dpy, "xterm"));
    XMapWindow(dpy, surface.window);
    vkEnumerateInstanceExtensionProperties(NULL, &count, NULL);
    if (vkCreateInstance(&info, NULL, &instance) != VK_SUCCESS || !vkGetInstanceProcAddr(instance, "vkCreateXlibSurfaceKHR") ||
        vkCreateXlibSurfaceKHR(instance, &surface, NULL, &out) != VK_SUCCESS)
        return 2;
    do
        XNextEvent(dpy, &e);
    while (e.type != KeyPress || XLookupKeysym(&e.xkey, 0) == NoSymbol);
    return 0;
}

/* Copyright (c) 2026 Mikołaj Mikołajczyk
 * SPDX-License-Identifier: MIT
 *
 * The part of Xlib that a game uses for its window, over SDL2: one screen, keyboard, mouse, and VK_KHR_xlib_surface.
 * A game's Linux code then builds and runs without a change. The headers are X.Org's. doc-39.
 *
 * Like Xlib without XInitThreads, all calls that take events come from one thread. */
#include <X11/Xatom.h>
#include <X11/Xcursor/Xcursor.h>
#include <X11/Xlib.h>
#include <X11/Xresource.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>

#include <SDL.h>
#include <SDL_vulkan.h>

#define VK_USE_PLATFORM_XLIB_KHR
#include <vulkan/vulkan.h>

#include <stdlib.h>
#include <string.h>

#define ROOT         ((Window)0x40000000)
#define HIDDEN       ((Cursor)1)
#define SHAPED       ((Cursor)2)
#define FIRST_ATOM   ((Atom)1000)
#define KEYCODE_BASE 8 /* X has no keycode below 8 */
#define QUEUE        256

typedef __typeof__(*(_XPrivDisplay)0) DisplayFields;

static DisplayFields display;
static Screen screen;
static Visual visual;
static int pointer_x, pointer_y;

static Display *the_display(void) { return (Display *)&display; }
static SDL_Window *to_sdl(Window w) { return SDL_GetWindowFromID((Uint32)w); }

/* ---- atoms ---- */

static char *atoms[64];

Atom XInternAtom(Display *dpy, const char *name, Bool only_if_exists)
{
    size_t i;
    (void)dpy;
    for (i = 0; i < SDL_arraysize(atoms) && atoms[i]; ++i)
        if (strcmp(atoms[i], name) == 0)
            return FIRST_ATOM + i;
    if (only_if_exists || i == SDL_arraysize(atoms) || !(atoms[i] = strdup(name)))
        return None;
    return FIRST_ATOM + i;
}

static Bool is_atom(Atom atom, const char *name)
{
    return atom >= FIRST_ATOM && atom < FIRST_ATOM + SDL_arraysize(atoms) && atoms[atom - FIRST_ATOM] &&
           strcmp(atoms[atom - FIRST_ATOM], name) == 0;
}

/* ---- events ---- */

static XEvent queue[QUEUE];
static unsigned queue_head, queue_size;
static char texts[QUEUE][8];          /* the text of a key event, by its serial number */
static unsigned long serial;
static char key_text[SDL_NUM_SCANCODES][8];

static XEvent *push(int type, Uint32 window)
{
    XEvent *e;
    if (queue_size == QUEUE)
        return NULL;
    e = &queue[(queue_head + queue_size++) % QUEUE];
    memset(e, 0, sizeof *e);
    e->type = type;
    e->xany.serial = ++serial;
    e->xany.display = the_display();
    e->xany.window = window;
    return e;
}

static void push_key(int type, Uint32 window, unsigned keycode, const char *text)
{
    XEvent *e = push(type, window);
    if (!e)
        return;
    e->xkey.root = ROOT;
    e->xkey.keycode = keycode;
    e->xkey.x = pointer_x;
    e->xkey.y = pointer_y;
    e->xkey.same_screen = True;
    memcpy(texts[e->xkey.serial % QUEUE], text, sizeof texts[0]);
}

static void push_button(int type, Uint32 window, unsigned button)
{
    XEvent *e = push(type, window);
    if (!e)
        return;
    e->xbutton.root = ROOT;
    e->xbutton.button = button;
    e->xbutton.x = pointer_x;
    e->xbutton.y = pointer_y;
    e->xbutton.same_screen = True;
}

/* Copies one UTF-8 character and returns its length. */
static size_t one_character(char out[8], const char *text)
{
    size_t n = 1;
    memset(out, 0, 8);
    while (n < 4 && ((unsigned char)text[n] & 0xc0) == 0x80)
        ++n;
    memcpy(out, text, n);
    return n;
}

static void key_event(const SDL_KeyboardEvent *k)
{
    const SDL_Scancode scan = k->keysym.scancode;
    SDL_Event next;

    if (scan <= 0 || scan >= SDL_NUM_SCANCODES)
        return;
    if (k->type == SDL_KEYDOWN) {
        memset(key_text[scan], 0, sizeof key_text[0]);
        /* SDL sends the text of a key right after the key. */
        if (SDL_PeepEvents(&next, 1, SDL_PEEKEVENT, SDL_FIRSTEVENT, SDL_LASTEVENT) == 1 && next.type == SDL_TEXTINPUT) {
            SDL_PeepEvents(&next, 1, SDL_GETEVENT, SDL_TEXTINPUT, SDL_TEXTINPUT);
            one_character(key_text[scan], next.text.text);
        }
    }
    push_key(k->type == SDL_KEYDOWN ? KeyPress : KeyRelease, k->windowID, (unsigned)scan + KEYCODE_BASE, key_text[scan]);
}

static void window_event(const SDL_WindowEvent *w)
{
    XEvent *e;
    switch (w->event) {
    case SDL_WINDOWEVENT_SIZE_CHANGED:
        if ((e = push(ConfigureNotify, w->windowID))) {
            e->xconfigure.event = w->windowID;
            e->xconfigure.width = w->data1;
            e->xconfigure.height = w->data2;
        }
        break;
    case SDL_WINDOWEVENT_EXPOSED:
        if ((e = push(Expose, w->windowID)))
            SDL_GetWindowSize(to_sdl(w->windowID), &e->xexpose.width, &e->xexpose.height);
        break;
    case SDL_WINDOWEVENT_FOCUS_GAINED:
        push(FocusIn, w->windowID);
        break;
    case SDL_WINDOWEVENT_FOCUS_LOST:
        push(FocusOut, w->windowID);
        break;
    default:
        break;
    }
}

static void translate(const SDL_Event *s)
{
    XEvent *e;
    int i;

    switch (s->type) {
    case SDL_QUIT: {
        SDL_Window *w = SDL_GetKeyboardFocus();
        if ((e = push(ClientMessage, w ? SDL_GetWindowID(w) : 1))) {
            e->xclient.message_type = XInternAtom(NULL, "WM_PROTOCOLS", False);
            e->xclient.format = 32;
            e->xclient.data.l[0] = (long)XInternAtom(NULL, "WM_DELETE_WINDOW", False);
        }
        break;
    }
    case SDL_WINDOWEVENT:
        window_event(&s->window);
        break;
    case SDL_KEYDOWN:
    case SDL_KEYUP:
        key_event(&s->key);
        break;
    case SDL_TEXTINPUT: { /* no key: from the system's on-screen keyboard */
        const char *t = s->text.text;
        while (*t) {
            char c[8];
            t += one_character(c, t);
            push_key(KeyPress, s->text.windowID, 0, c);
            push_key(KeyRelease, s->text.windowID, 0, c);
        }
        break;
    }
    case SDL_MOUSEMOTION:
        if (SDL_GetRelativeMouseMode()) {
            pointer_x += s->motion.xrel;
            pointer_y += s->motion.yrel;
        } else {
            pointer_x = s->motion.x;
            pointer_y = s->motion.y;
        }
        if ((e = push(MotionNotify, s->motion.windowID))) {
            e->xmotion.root = ROOT;
            e->xmotion.x = pointer_x;
            e->xmotion.y = pointer_y;
            e->xmotion.same_screen = True;
        }
        break;
    case SDL_MOUSEBUTTONDOWN:
    case SDL_MOUSEBUTTONUP:
        /* Buttons 1 to 3 have the same numbers; X puts the wheel at 4 to 7 and the others after it. */
        push_button(s->type == SDL_MOUSEBUTTONDOWN ? ButtonPress : ButtonRelease, s->button.windowID,
                    s->button.button <= 3 ? s->button.button : s->button.button + 4u);
        break;
    case SDL_MOUSEWHEEL:
        for (i = SDL_abs(s->wheel.y); i > 0; --i) {
            const unsigned button = s->wheel.y > 0 ? Button4 : Button5;
            push_button(ButtonPress, s->wheel.windowID, button);
            push_button(ButtonRelease, s->wheel.windowID, button);
        }
        break;
    default:
        break;
    }
}

int XPending(Display *dpy)
{
    SDL_Event e;
    (void)dpy;
    while (queue_size == 0 && SDL_PollEvent(&e))
        translate(&e);
    return (int)queue_size;
}

int XNextEvent(Display *dpy, XEvent *out)
{
    while (XPending(dpy) == 0)
        SDL_WaitEvent(NULL);
    *out = queue[queue_head];
    queue_head = (queue_head + 1) % QUEUE;
    --queue_size;
    return 0;
}

/* Only what is translated already is searched. SDL's queue holds movements, which stay right after a warp. */
Bool XCheckMaskEvent(Display *dpy, long mask, XEvent *out)
{
    unsigned i, k;
    (void)dpy;
    for (i = 0; i < queue_size; ++i) {
        const int type = queue[(queue_head + i) % QUEUE].type;
        if (((mask & PointerMotionMask) && type == MotionNotify) || ((mask & KeyPressMask) && type == KeyPress) ||
            ((mask & KeyReleaseMask) && type == KeyRelease) || ((mask & ButtonPressMask) && type == ButtonPress) ||
            ((mask & ButtonReleaseMask) && type == ButtonRelease)) {
            *out = queue[(queue_head + i) % QUEUE];
            for (k = i; k + 1 < queue_size; ++k)
                queue[(queue_head + k) % QUEUE] = queue[(queue_head + k + 1) % QUEUE];
            --queue_size;
            return True;
        }
    }
    return False;
}

/* A program asks the window manager for full screen with a message to the root window. */
Status XSendEvent(Display *dpy, Window w, Bool propagate, long mask, XEvent *e)
{
    (void)dpy, (void)w, (void)propagate, (void)mask;
    if (e->type == ClientMessage && is_atom(e->xclient.message_type, "_NET_WM_STATE") &&
        (is_atom((Atom)e->xclient.data.l[1], "_NET_WM_STATE_FULLSCREEN") ||
         is_atom((Atom)e->xclient.data.l[2], "_NET_WM_STATE_FULLSCREEN"))) {
        SDL_Window *s = to_sdl(e->xclient.window);
        const Bool now = s && (SDL_GetWindowFlags(s) & SDL_WINDOW_FULLSCREEN) != 0;
        const Bool want = e->xclient.data.l[0] == 2 ? !now : e->xclient.data.l[0] == 1;
        XEvent *p;
        if (!s || SDL_SetWindowFullscreen(s, want ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0) != 0)
            return 0;
        if ((p = push(PropertyNotify, (Uint32)e->xclient.window)))
            p->xproperty.atom = e->xclient.message_type;
    }
    return 1;
}

/* ---- the display and its window ---- */

Status XInitThreads(void) { return 1; }

Display *XOpenDisplay(const char *name)
{
    SDL_DisplayMode mode;
    (void)name;
    if (display.nscreens)
        return the_display();
    SDL_SetMainReady();
    if (SDL_InitSubSystem(SDL_INIT_VIDEO) != 0 || SDL_GetDesktopDisplayMode(0, &mode) != 0)
        return NULL;
    visual.visualid = 1;
    visual.class = TrueColor;
    visual.red_mask = 0xff0000;
    visual.green_mask = 0xff00;
    visual.blue_mask = 0xff;
    visual.bits_per_rgb = 8;
    visual.map_entries = 256;
    screen.display = the_display();
    screen.root = ROOT;
    screen.width = mode.w;
    screen.height = mode.h;
    screen.mwidth = mode.w * 254 / 960; /* 96 dots to an inch */
    screen.mheight = mode.h * 254 / 960;
    screen.root_depth = 24;
    screen.root_visual = &visual;
    display.fd = -1;
    display.proto_major_version = 11;
    display.vendor = (char *)"orbsdk";
    display.display_name = (char *)":0";
    display.min_keycode = KEYCODE_BASE;
    display.max_keycode = 255;
    display.nscreens = 1;
    display.screens = &screen;
    return the_display();
}

int XCloseDisplay(Display *dpy) { (void)dpy; return 0; }
int XSync(Display *dpy, Bool discard) { (void)dpy; if (discard) queue_size = 0; return 0; }
int XFlush(Display *dpy) { (void)dpy; return 0; }
int XFree(void *data) { free(data); return 1; }
VisualID XVisualIDFromVisual(Visual *v) { return v->visualid; }

XVisualInfo *XGetVisualInfo(Display *dpy, long mask, XVisualInfo *wanted, int *count)
{
    XVisualInfo *v = calloc(1, sizeof *v);
    (void)dpy, (void)mask, (void)wanted;
    *count = v ? 1 : 0;
    if (v) {
        v->visual = &visual;
        v->visualid = visual.visualid;
        v->depth = screen.root_depth;
        v->class = visual.class;
        v->red_mask = visual.red_mask;
        v->green_mask = visual.green_mask;
        v->blue_mask = visual.blue_mask;
        v->colormap_size = visual.map_entries;
        v->bits_per_rgb = visual.bits_per_rgb;
    }
    return v;
}

Colormap XCreateColormap(Display *dpy, Window w, Visual *v, int alloc) { (void)dpy, (void)w, (void)v, (void)alloc; return 1; }
int XFreeColormap(Display *dpy, Colormap c) { (void)dpy, (void)c; return 0; }

Window XCreateWindow(Display *dpy, Window parent, int x, int y, unsigned width, unsigned height, unsigned border, int depth,
                     unsigned class, Visual *v, unsigned long mask, XSetWindowAttributes *attributes)
{
    SDL_Window *w = SDL_CreateWindow("", x, y, (int)width, (int)height, SDL_WINDOW_VULKAN | SDL_WINDOW_RESIZABLE);
    (void)dpy, (void)parent, (void)border, (void)depth, (void)class, (void)v, (void)mask, (void)attributes;
    if (!w)
        SDL_Log("x11: SDL_CreateWindow: %s", SDL_GetError());
    return w ? SDL_GetWindowID(w) : None;
}

int XDestroyWindow(Display *dpy, Window w) { (void)dpy; SDL_DestroyWindow(to_sdl(w)); return 0; }
int XMapWindow(Display *dpy, Window w) { (void)dpy; SDL_ShowWindow(to_sdl(w)); return 0; }
int XStoreName(Display *dpy, Window w, const char *name) { (void)dpy; SDL_SetWindowTitle(to_sdl(w), name); return 0; }
Status XSetWMProtocols(Display *dpy, Window w, Atom *protocols, int count) { (void)dpy, (void)w, (void)protocols, (void)count; return 1; }

void Xutf8SetWMProperties(Display *dpy, Window w, const char *name, const char *icon, char **argv, int argc, XSizeHints *size,
                          XWMHints *wm, XClassHint *class)
{
    (void)icon, (void)argv, (void)argc, (void)size, (void)wm, (void)class;
    XStoreName(dpy, w, name);
}

Status XGetWindowAttributes(Display *dpy, Window w, XWindowAttributes *out)
{
    (void)dpy;
    memset(out, 0, sizeof *out);
    if (w == ROOT) {
        out->width = screen.width;
        out->height = screen.height;
    } else if (to_sdl(w)) {
        SDL_GetWindowPosition(to_sdl(w), &out->x, &out->y);
        SDL_GetWindowSize(to_sdl(w), &out->width, &out->height);
    } else {
        return 0;
    }
    out->depth = screen.root_depth;
    out->visual = &visual;
    out->root = ROOT;
    out->class = InputOutput;
    out->map_state = IsViewable;
    out->screen = &screen;
    return 1;
}

int XChangeProperty(Display *dpy, Window w, Atom property, Atom type, int format, int mode, const unsigned char *data, int count)
{
    (void)dpy, (void)w, (void)property, (void)type, (void)format, (void)mode, (void)data, (void)count;
    return 1;
}

int XGetWindowProperty(Display *dpy, Window w, Atom property, long offset, long length, Bool delete, Atom wanted, Atom *type,
                       int *format, unsigned long *count, unsigned long *left, unsigned char **data)
{
    (void)offset, (void)length, (void)delete, (void)wanted;
    *type = None;
    *format = 0;
    *count = *left = 0;
    *data = NULL;
    if (is_atom(property, "_NET_WM_STATE") && to_sdl(w) && (SDL_GetWindowFlags(to_sdl(w)) & SDL_WINDOW_FULLSCREEN)) {
        Atom *state = malloc(sizeof *state);
        if (!state)
            return BadAlloc;
        *state = XInternAtom(dpy, "_NET_WM_STATE_FULLSCREEN", False);
        *type = XA_ATOM;
        *format = 32;
        *count = 1;
        *data = (unsigned char *)state;
    }
    return Success;
}

/* ---- the pointer: a hidden one is only a number, moved by what the mouse reports ---- */

int XWarpPointer(Display *dpy, Window from, Window to, int from_x, int from_y, unsigned from_w, unsigned from_h, int x, int y)
{
    (void)dpy, (void)from, (void)from_x, (void)from_y, (void)from_w, (void)from_h;
    pointer_x = to == None ? pointer_x + x : x;
    pointer_y = to == None ? pointer_y + y : y;
    if (!SDL_GetRelativeMouseMode())
        SDL_WarpMouseInWindow(to_sdl(to), pointer_x, pointer_y);
    return 0;
}

Pixmap XCreateBitmapFromData(Display *dpy, Drawable d, const char *data, unsigned width, unsigned height)
{
    (void)dpy, (void)d, (void)data, (void)width, (void)height;
    return 1;
}

Cursor XCreatePixmapCursor(Display *dpy, Pixmap source, Pixmap mask, XColor *front, XColor *back, unsigned x, unsigned y)
{
    (void)dpy, (void)source, (void)mask, (void)front, (void)back, (void)x, (void)y;
    return HIDDEN; /* a game makes a cursor from a bitmap to have none */
}

int XDefineCursor(Display *dpy, Window w, Cursor c)
{
    (void)dpy, (void)w;
    SDL_SetRelativeMouseMode(c == HIDDEN ? SDL_TRUE : SDL_FALSE);
    return 0;
}

int XUndefineCursor(Display *dpy, Window w) { return XDefineCursor(dpy, w, None); }
int XFreePixmap(Display *dpy, Pixmap p) { (void)dpy, (void)p; return 0; }
int XFreeCursor(Display *dpy, Cursor c) { (void)dpy, (void)c; return 0; }
Cursor XcursorLibraryLoadCursor(Display *dpy, const char *name) { (void)dpy, (void)name; return SHAPED; }

/* ---- the keyboard ---- */

static KeySym to_keysym(SDL_Scancode scan)
{
    static const struct { SDL_Scancode scan; KeySym sym; } keys[] = {
        { SDL_SCANCODE_LCTRL, XK_Control_L }, { SDL_SCANCODE_RCTRL, XK_Control_R },
        { SDL_SCANCODE_LSHIFT, XK_Shift_L }, { SDL_SCANCODE_RSHIFT, XK_Shift_R },
        { SDL_SCANCODE_LALT, XK_Alt_L }, { SDL_SCANCODE_RALT, XK_Alt_R },
        { SDL_SCANCODE_LGUI, XK_Super_L }, { SDL_SCANCODE_RGUI, XK_Super_R },
        { SDL_SCANCODE_INSERT, XK_Insert }, { SDL_SCANCODE_DELETE, XK_Delete },
        { SDL_SCANCODE_HOME, XK_Home }, { SDL_SCANCODE_END, XK_End },
        { SDL_SCANCODE_PAGEUP, XK_Page_Up }, { SDL_SCANCODE_PAGEDOWN, XK_Page_Down },
        { SDL_SCANCODE_LEFT, XK_Left }, { SDL_SCANCODE_RIGHT, XK_Right },
        { SDL_SCANCODE_UP, XK_Up }, { SDL_SCANCODE_DOWN, XK_Down },
        { SDL_SCANCODE_ESCAPE, XK_Escape }, { SDL_SCANCODE_TAB, XK_Tab },
        { SDL_SCANCODE_BACKSPACE, XK_BackSpace }, { SDL_SCANCODE_PAUSE, XK_Pause },
        { SDL_SCANCODE_RETURN, XK_Return }, { SDL_SCANCODE_KP_ENTER, XK_KP_Enter },
        { SDL_SCANCODE_CAPSLOCK, XK_Caps_Lock }, { SDL_SCANCODE_NUMLOCKCLEAR, XK_Num_Lock },
        { SDL_SCANCODE_SCROLLLOCK, XK_Scroll_Lock }, { SDL_SCANCODE_PRINTSCREEN, XK_Print },
        { SDL_SCANCODE_KP_DIVIDE, XK_KP_Divide }, { SDL_SCANCODE_KP_MULTIPLY, XK_KP_Multiply },
        { SDL_SCANCODE_KP_MINUS, XK_KP_Subtract }, { SDL_SCANCODE_KP_PLUS, XK_KP_Add },
        { SDL_SCANCODE_KP_PERIOD, XK_KP_Decimal }, { SDL_SCANCODE_KP_0, XK_KP_0 },
    };
    size_t i;
    SDL_Keycode key;

    for (i = 0; i < SDL_arraysize(keys); ++i)
        if (keys[i].scan == scan)
            return keys[i].sym;
    if (scan >= SDL_SCANCODE_F1 && scan <= SDL_SCANCODE_F12)
        return XK_F1 + (KeySym)(scan - SDL_SCANCODE_F1);
    if (scan >= SDL_SCANCODE_KP_1 && scan <= SDL_SCANCODE_KP_9)
        return XK_KP_1 + (KeySym)(scan - SDL_SCANCODE_KP_1);
    key = SDL_GetKeyFromScancode(scan); /* a printable key: the character without modifiers, as in X */
    return key >= 0x20 && key < 0x100 ? (KeySym)key : NoSymbol;
}

KeySym XLookupKeysym(XKeyEvent *e, int index)
{
    (void)index;
    return e->keycode >= KEYCODE_BASE ? to_keysym((SDL_Scancode)(e->keycode - KEYCODE_BASE)) : NoSymbol;
}

int Xutf8LookupString(XIC ic, XKeyPressedEvent *e, char *buffer, int size, KeySym *sym, Status *status)
{
    const char *text = texts[e->serial % QUEUE];
    const int length = (int)strlen(text);
    const KeySym key = XLookupKeysym(e, 0);
    (void)ic;
    if (sym)
        *sym = key;
    if (length > size) {
        *status = XBufferOverflow;
        return length;
    }
    memcpy(buffer, text, (size_t)length);
    *status = length && key ? XLookupBoth : length ? XLookupChars : key ? XLookupKeySym : XLookupNone;
    return length;
}

int XLookupString(XKeyEvent *e, char *buffer, int size, KeySym *sym, XComposeStatus *compose)
{
    Status status;
    const int length = Xutf8LookupString(NULL, e, buffer, size, sym, &status);
    (void)compose;
    if (status != XBufferOverflow)
        return length;
    memcpy(buffer, texts[e->serial % QUEUE], (size_t)size); /* this function has no status, and cuts the text */
    return size;
}

int XRefreshKeyboardMapping(XMappingEvent *e) { (void)e; return 0; }
char *XSetLocaleModifiers(const char *modifiers) { (void)modifiers; return (char *)""; }
XIM XOpenIM(Display *dpy, struct _XrmHashBucketRec *db, char *name, char *class) { (void)dpy, (void)db, (void)name, (void)class; return (XIM)&display; }
Status XCloseIM(XIM im) { (void)im; return 1; }
XIC XCreateIC(XIM im, ...) { (void)im; return (XIC)&display; }
void XDestroyIC(XIC ic) { (void)ic; }
void XSetICFocus(XIC ic) { (void)ic; }
void XUnsetICFocus(XIC ic) { (void)ic; }
void XrmInitialize(void) {}
char *XResourceManagerString(Display *dpy) { (void)dpy; return NULL; }

/* ---- Vulkan: the program sees VK_KHR_xlib_surface where the driver has VK_EXT_headless_surface ---- */

VkResult __real_vkEnumerateInstanceExtensionProperties(const char *layer, uint32_t *count, VkExtensionProperties *out);
VkResult __real_vkCreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *allocator, VkInstance *instance);
PFN_vkVoidFunction __real_vkGetInstanceProcAddr(VkInstance instance, const char *name);

VkResult __wrap_vkEnumerateInstanceExtensionProperties(const char *layer, uint32_t *count, VkExtensionProperties *out)
{
    const VkResult result = __real_vkEnumerateInstanceExtensionProperties(layer, count, out);
    uint32_t i;
    for (i = 0; out && i < *count; ++i)
        if (strcmp(out[i].extensionName, VK_EXT_HEADLESS_SURFACE_EXTENSION_NAME) == 0) {
            strcpy(out[i].extensionName, VK_KHR_XLIB_SURFACE_EXTENSION_NAME);
            out[i].specVersion = VK_KHR_XLIB_SURFACE_SPEC_VERSION;
        }
    return result;
}

VkResult __wrap_vkCreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *allocator, VkInstance *instance)
{
    VkInstanceCreateInfo copy = *info;
    const char **names = calloc(info->enabledExtensionCount + 1u, sizeof *names);
    VkResult result;
    uint32_t i;

    if (!names)
        return VK_ERROR_OUT_OF_HOST_MEMORY;
    for (i = 0; i < info->enabledExtensionCount; ++i)
        names[i] = strcmp(info->ppEnabledExtensionNames[i], VK_KHR_XLIB_SURFACE_EXTENSION_NAME) == 0
                       ? VK_EXT_HEADLESS_SURFACE_EXTENSION_NAME
                       : info->ppEnabledExtensionNames[i];
    copy.ppEnabledExtensionNames = names;
    result = __real_vkCreateInstance(&copy, allocator, instance);
    free(names);
    return result;
}

VkResult vkCreateXlibSurfaceKHR(VkInstance instance, const VkXlibSurfaceCreateInfoKHR *info, const VkAllocationCallbacks *allocator,
                                VkSurfaceKHR *surface)
{
    (void)allocator;
    if (SDL_Vulkan_CreateSurface(to_sdl(info->window), instance, surface))
        return VK_SUCCESS;
    SDL_Log("x11: SDL_Vulkan_CreateSurface: %s", SDL_GetError());
    return VK_ERROR_INITIALIZATION_FAILED;
}

VkBool32 vkGetPhysicalDeviceXlibPresentationSupportKHR(VkPhysicalDevice device, uint32_t family, Display *dpy, VisualID id)
{
    (void)device, (void)family, (void)dpy, (void)id;
    return VK_TRUE;
}

PFN_vkVoidFunction __wrap_vkGetInstanceProcAddr(VkInstance instance, const char *name)
{
    if (strcmp(name, "vkEnumerateInstanceExtensionProperties") == 0)
        return (PFN_vkVoidFunction)__wrap_vkEnumerateInstanceExtensionProperties;
    if (strcmp(name, "vkCreateInstance") == 0)
        return (PFN_vkVoidFunction)__wrap_vkCreateInstance;
    if (strcmp(name, "vkCreateXlibSurfaceKHR") == 0)
        return (PFN_vkVoidFunction)vkCreateXlibSurfaceKHR;
    if (strcmp(name, "vkGetPhysicalDeviceXlibPresentationSupportKHR") == 0)
        return (PFN_vkVoidFunction)vkGetPhysicalDeviceXlibPresentationSupportKHR;
    return __real_vkGetInstanceProcAddr(instance, name);
}

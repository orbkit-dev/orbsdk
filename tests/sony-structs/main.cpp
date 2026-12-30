// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What the code of Sony's libraries does not show about their structures, and a person at the console can (orb-88):
// the pad's axes, colours and motors, the counters of the flips and of the blanking, and the end of the IME dialog.
// The screen says what to do. It asserts nothing. The lines have the form of tests/g1-smoke/measure_sce.cpp, which
// orbatlas's ingest-klog reads; text has the tag "note". No user id and no typed text is printed.
#include <cerrno>
#include <csetjmp>
#include <csignal>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <iterator>
#include <stb/stb_easy_font.h>
#include <unistd.h>
#include <x86intrin.h>

// Declared here, because the headers are what the result is for. The prototypes are orbabi's.
extern "C" {
int32_t sceVideoOutOpen(int32_t user, int32_t bus, int32_t index, const uint32_t* param);
void    sceVideoOutSetBufferAttribute(void* attribute, uint32_t format, uint32_t tiling, uint32_t aspect, uint32_t width, uint32_t height, uint32_t pitch);
int32_t sceVideoOutRegisterBuffers(int32_t handle, int32_t start, void* const* addresses, int32_t count, const void* attribute);
int32_t sceVideoOutSetFlipRate(int32_t handle, int32_t rate);
int32_t sceVideoOutSubmitFlip(int32_t handle, int32_t index, int32_t mode, int64_t arg);
int32_t sceVideoOutIsFlipPending(int32_t handle);
int32_t sceVideoOutGetFlipStatus(int32_t handle, void* status);
int32_t sceVideoOutGetVblankStatus(int32_t handle, void* status);
int32_t scePadInit(void);
int32_t scePadOpen(int32_t user, int32_t type, int32_t index);
int32_t scePadReadState(int32_t handle, void* data);
int32_t scePadGetControllerInformation(int32_t handle, void* information);
int32_t scePadSetLightBar(int32_t handle, const uint8_t* color);
int32_t scePadResetLightBar(int32_t handle);
int32_t scePadSetVibration(int32_t handle, const uint8_t* vibration);
int32_t sceUserServiceInitialize(const int32_t* priority);
int32_t sceUserServiceGetInitialUser(int32_t* user);
int32_t sceSysmoduleLoadModule(uint32_t id);
int32_t sceSystemServiceHideSplashScreen(void);
int32_t sceCommonDialogInitialize(void);
int32_t sceImeDialogInit(const void* param, const void* extended);
int32_t sceImeDialogGetStatus(void);
int32_t sceImeDialogGetResult(uint32_t* result);
uint32_t sceImeDialogTerm(void);
size_t  sceKernelGetDirectMemorySize(void);
int32_t sceKernelAllocateDirectMemory(int64_t from, int64_t to, size_t length, uint64_t alignment, int32_t type, int64_t* offset);
int32_t sceKernelMapDirectMemory(void** address, size_t length, int32_t protection, int32_t flags, int64_t offset, uint64_t alignment);
uint64_t sceKernelGetProcessTime(void);
int32_t sceKernelGetSystemSwVersion(void* version);
}

namespace {

constexpr size_t kBuf = 1024;
constexpr int kWidth = 1920, kHeight = 1080;
constexpr size_t kFrame = 8 << 20;
alignas(16) unsigned char g_a[kBuf], g_b[kBuf];
int32_t g_user, g_video = -1, g_pad = -1;
uint32_t* g_pixels[2];
int g_back;
int64_t g_flips = 0x1000;

// Button bits as orbdata has them; the first pad step checks them.
constexpr uint32_t kSquare = 0x8000, kCross = 0x4000, kCircle = 0x2000, kTriangle = 0x1000;

void say(const char* format, ...) {
  char line[512];
  va_list ap;
  va_start(ap, format);
  int n = vsnprintf(line, sizeof line - 1, format, ap);
  va_end(ap);
  if (n < 0) return;
  if (n > int(sizeof line) - 2) n = sizeof line - 2;
  line[n] = '\n';
  (void)!write(1, line, size_t(n) + 1);
}

sigjmp_buf g_step;
volatile int g_signal;
void on_fault(int sig) {
  g_signal = sig;
  siglongjmp(g_step, 1);
}
void step(const char* name, void (*body)()) {
  say("sce.step      begin %s", name);
  if (sigsetjmp(g_step, 1) == 0) body();
  else say("sce.step      %s ended by signal %d", name, g_signal);
}

// Calls twice, over 0xAA and over 0x55, and prints what changed from byte `from` on. The bytes before `from` are input.
template <class Call>
void two_fills(const char* tag, Call call, size_t from = 0) {
  memset(g_a, 0xAA, kBuf);
  errno = 0;
  const int32_t rc_a = call(g_a);
  const int err_a = errno;
  memset(g_b, 0x55, kBuf);
  errno = 0;
  const int32_t rc_b = call(g_b);
  const int err_b = errno;
  size_t first = kBuf, end = 0, holes = 0, hole_bytes = 0, only_a = 0, only_b = 0;
  for (size_t i = from; i < kBuf; ++i) {
    const bool a = g_a[i] != 0xAA, b = g_b[i] != 0x55;
    only_a += a && !b;
    only_b += b && !a;
    if (a || b) { if (first == kBuf) first = i; end = i + 1; }
  }
  bool inside = false;
  for (size_t i = first; i < end; ++i) {
    const bool untouched = g_a[i] == 0xAA && g_b[i] == 0x55;
    hole_bytes += untouched;
    holes += untouched && !inside;
    inside = untouched;
  }
  if (end == 0) say("sce.%-9s rc %d/%d, NOTHING written in %zu bytes", tag, rc_a, rc_b, kBuf);
  else say("sce.%-9s rc %d/%d, wrote [%zu, %zu) = %zu bytes of a %zu-byte buffer; %zu hole(s) totalling %zu bytes;"
           " %zu byte(s) in the 0xAA run only, %zu in the 0x55 run only",
           tag, rc_a, rc_b, first, end, end - first, kBuf, holes, hole_bytes, only_a, only_b);
  say("sce.note      %s: returned 0x%08x errno %d, then 0x%08x errno %d", tag, unsigned(rc_a), err_a, unsigned(rc_b), err_b);
  // The reader wants the place of each byte that one run alone shows as written.
  if (only_a || only_b) {
    char places[256] = "";
    int m = 0;
    for (size_t i = from; i < kBuf && m < 200; ++i) {
      const bool a = g_a[i] != 0xAA, b = g_b[i] != 0x55;
      if (a != b) m += snprintf(places + m, sizeof places - size_t(m), " %zu(%s)", i, a ? "AAonly" : "55only");
    }
    say("sce.%-9s unstable at:%s", tag, places);
  }
  if (from) {
    uint64_t input;
    memcpy(&input, g_a, sizeof input);
    say("sce.note      %s: the input at +0 is 0x%llx after the call", tag, (unsigned long long)input);
  }
  for (size_t at = 0; at < end; at += 32) {
    char row[128];
    int m = 0;
    for (size_t i = at; i < at + 32; ++i) m += snprintf(row + m, sizeof row - size_t(m), i % 8 == 7 ? "%02x  " : "%02x ", g_a[i]);
    say("sce.%-9s %04zx: %s", tag, at, row);
  }
}


uint64_t now() { return sceKernelGetProcessTime(); }

void draw(const char* text, uint32_t background = 0xFF202840) {
  while (sceVideoOutIsFlipPending(g_video) > 0) usleep(1000);
  uint32_t* p = g_pixels[g_back];
  for (int i = 0; i < kWidth * kHeight; ++i) p[i] = background;
  static char quads[200000];
  struct Vertex { float x, y, z; unsigned char color[4]; };
  constexpr int kScale = 4;
  char copy[600];
  snprintf(copy, sizeof copy, "%s", text);
  const int n = stb_easy_font_print(20, 40, copy, nullptr, quads, sizeof quads);
  for (int q = 0; q < n; ++q) {
    Vertex v[4];
    memcpy(v, quads + size_t(q) * sizeof v, sizeof v);
    for (int y = int(v[0].y) * kScale; y < int(v[2].y) * kScale && y < kHeight; ++y)
      for (int x = int(v[0].x) * kScale; x < int(v[2].x) * kScale && x < kWidth; ++x) p[y * kWidth + x] = 0xFFFFFFFF;
  }
  sceVideoOutSubmitFlip(g_video, g_back, 1, ++g_flips);
  g_back ^= 1;
}

void words(const char* tag, const void* data, size_t bytes) {
  char line[400];
  int m = 0;
  for (size_t at = 0; at < bytes; at += 8) {
    uint64_t v;
    memcpy(&v, static_cast<const char*>(data) + at, 8);
    m += snprintf(line + m, sizeof line - size_t(m), " +%02zx=%llx", at, (unsigned long long)v);
  }
  say("sce.note      %s: time %llu us, tsc %llx:%s", tag, (unsigned long long)now(), (unsigned long long)__rdtsc(), line);
}

void flip_status(const char* tag) {
  unsigned char s[0x80] = {};
  sceVideoOutGetFlipStatus(g_video, s);
  words(tag, s, 0x40);
}

bool video() {
  g_video = sceVideoOutOpen(0xFF, 0, 0, nullptr);
  int64_t offset = 0;
  void* memory = nullptr;
  int32_t rc = sceKernelAllocateDirectMemory(0, int64_t(sceKernelGetDirectMemorySize()), 2 * kFrame, 0x200000, 3, &offset);
  if (rc == 0) rc = sceKernelMapDirectMemory(&memory, 2 * kFrame, 0x33, 0, offset, 0x200000);
  say("sce.note      video: open 0x%08x, memory 0x%08x", unsigned(g_video), unsigned(rc));
  if (g_video < 0 || rc != 0) return false;
  memset(memory, 0, 2 * kFrame);
  void* both[2] = {memory, static_cast<char*>(memory) + kFrame};
  g_pixels[0] = static_cast<uint32_t*>(both[0]);
  g_pixels[1] = static_cast<uint32_t*>(both[1]);
  two_fills("flip0", [](void* out) { return sceVideoOutGetFlipStatus(g_video, out); });
  unsigned char attribute[0x40] = {};
  sceVideoOutSetBufferAttribute(attribute, 0x80000000, 1, 0, kWidth, kHeight, kWidth);
  rc = sceVideoOutRegisterBuffers(g_video, 0, both, 2, attribute);
  sceVideoOutSetFlipRate(g_video, 0);
  say("sce.note      video: register 0x%08x", unsigned(rc));
  sceSystemServiceHideSplashScreen();
  return rc >= 0;
}

// Flips with known arguments, and the status whenever it changes.
void flips() {
  flip_status("flips: before");
  for (int round = 0; round < 2; ++round) {
    const int count = round == 0 ? 1 : 3;
    for (int i = 0; i < count; ++i) {
      const int64_t arg = 0x0A0B0C0D00000000 + round * 16 + i;
      const uint64_t t = now(), tsc = __rdtsc();
      const int32_t rc = sceVideoOutSubmitFlip(g_video, i & 1, 1, arg);
      say("sce.note      flips: submitted buffer %d, argument 0x%llx at %llu us, tsc %llx, rc 0x%08x", i & 1, (long long)arg,
          (unsigned long long)t, (unsigned long long)tsc, unsigned(rc));
    }
    unsigned char last[0x40] = {};
    for (const uint64_t end = now() + 120000; now() < end; usleep(500)) {
      unsigned char s[0x80] = {};
      sceVideoOutGetFlipStatus(g_video, s);
      if (memcmp(s, last, sizeof last) == 0) continue;
      memcpy(last, s, sizeof last);
      words("flips: changed", s, sizeof last);
    }
  }
  two_fills("flip", [](void* out) { return sceVideoOutGetFlipStatus(g_video, out); });
  two_fills("vblank", [](void* out) { return sceVideoOutGetVblankStatus(g_video, out); });
  for (int i = 0; i < 4; ++i, usleep(250000)) {
    unsigned char s[0x40] = {};
    sceVideoOutGetVblankStatus(g_video, s);
    words("vblank", s, 0x28);
  }
}

struct State { unsigned char b[0x80]; uint32_t buttons() const { uint32_t v; memcpy(&v, b, 4); return v; } };
State read_pad() {
  State s = {};
  scePadReadState(g_pad, &s);
  return s;
}
void state(const char* tag, const State& s) {
  say("sce.note      %s: state at %llu us", tag, (unsigned long long)now());
  for (size_t at = 0; at < 0x78; at += 24) {
    char row[100];
    int m = 0;
    for (size_t i = at; i < at + 24; ++i) m += snprintf(row + m, sizeof row - size_t(m), i % 4 == 3 ? "%02x  " : "%02x ", s.b[i]);
    say("sce.note      %s: +%02zx %s", tag, at, row);
  }
}
void release() {
  for (const uint64_t end = now() + 10000000; now() < end && read_pad().buttons() != 0;) usleep(4000);
}
// Waits for one of the buttons and gives the state at that moment; 0 buttons after the time limit.
State ask(const char* text, uint32_t mask, int seconds = 60) {
  release();
  draw(text);
  for (const uint64_t end = now() + uint64_t(seconds) * 1000000; now() < end; usleep(4000)) {
    const State s = read_pad();
    if (s.buttons() & mask) return s;
  }
  return {};
}

void pad_open() {
  const int32_t init = scePadInit();
  g_pad = scePadOpen(g_user, 0, 0);
  say("sce.note      pad: init 0x%08x, open %s0x%08x", unsigned(init), g_pad < 0 ? "failed " : "", unsigned(g_pad));
  if (g_pad < 0) return;
  usleep(300000);
  two_fills("padinfo", [](void* out) { return scePadGetControllerInformation(g_pad, out); });
  two_fills("padstate", [](void* out) { return scePadReadState(g_pad, out); });
}

void buttons() {
  static const char* const names[] = {"CROSS", "CIRCLE", "SQUARE", "TRIANGLE", "UP", "RIGHT", "DOWN", "LEFT", "L1", "R1",
                                      "L2 (all the way)", "R2 (all the way)", "L3 (press the left stick)", "R3 (press the right stick)",
                                      "OPTIONS", "the TOUCH PAD (click it)"};
  int number = 0;
  for (const char* name : names) {
    char text[200];
    snprintf(text, sizeof text, "Buttons %d/%zu\n\nPress and release:\n\n%s\n\n(skipped after 15 s)", ++number, std::size(names), name);
    release();
    draw(text);
    uint32_t seen = 0;
    int l2 = 0, r2 = 0;
    for (const uint64_t end = now() + 15000000; now() < end; usleep(4000)) {
      const State s = read_pad();
      seen |= s.buttons();
      if (s.b[8] > l2) l2 = s.b[8];
      if (s.b[9] > r2) r2 = s.b[9];
      if (seen && s.buttons() == 0) break;
    }
    say("sce.note      button: %s: bits 0x%08x, most at +08 %d, at +09 %d", name, seen, l2, r2);
  }
}

void positions() {
  static const char* const holds[] = {
      "Lay the pad flat on a table.", "Hold the pad upright: the light bar points UP to the ceiling.",
      "Hold the pad on its LEFT side: the left grip is DOWN.", "Push the LEFT stick fully to the LEFT.",
      "Push the LEFT stick fully UP.", "Push the RIGHT stick fully to the LEFT.", "Push the RIGHT stick fully UP.",
      "Hold one finger in the TOP LEFT corner of the touch pad.", "Hold one finger in the BOTTOM RIGHT corner of the touch pad.",
      "Hold TWO fingers on the touch pad."};
  int number = 0;
  for (const char* hold : holds) {
    char text[300], tag[24];
    snprintf(text, sizeof text, "Positions %d/%zu\n\n%s\n\nKeep it so and press CROSS\n(L1 if you cannot reach CROSS)", ++number, std::size(holds), hold);
    snprintf(tag, sizeof tag, "position %d", number);
    const State s = ask(text, kCross | 0x400);
    say("sce.note      %s: %s%s", tag, hold, s.buttons() ? "" : " (no answer)");
    if (s.buttons()) state(tag, s);
  }
  // Which component of the angular velocity follows which turn: the largest value of each, with its sign.
  static const char* const turns[] = {"Tilt the light bar UP, fast.", "Turn the pad LEFT like a steering wheel, fast.",
                                      "Turn the pad LEFT flat on the table, fast."};
  for (const char* turn : turns) {
    char text[300];
    snprintf(text, sizeof text, "Movement\n\nPress CROSS. When the screen turns GREEN:\n\n%s", turn);
    if (!ask(text, kCross).buttons()) { say("sce.note      turn: %s (no answer)", turn); continue; }
    usleep(500000);
    draw(turn, 0xFF106020);
    float most[3] = {};
    for (const uint64_t end = now() + 2000000; now() < end; usleep(4000)) {
      float v[3];
      memcpy(v, read_pad().b + 0x28, sizeof v);
      for (int i = 0; i < 3; ++i)
        if (__builtin_fabsf(v[i]) > __builtin_fabsf(most[i])) most[i] = v[i];
    }
    say("sce.note      turn: %s largest at +28 %.3f, +2c %.3f, +30 %.3f", turn, double(most[0]), double(most[1]), double(most[2]));
  }
}

const char* answer(uint32_t b, const char* square, const char* triangle, const char* cross, const char* circle) {
  return b & kSquare ? square : b & kTriangle ? triangle : b & kCross ? cross : b & kCircle ? circle : "no answer";
}

void light_and_motors() {
  constexpr uint32_t kAny = kSquare | kTriangle | kCross | kCircle;
  for (int i = 0; i < 3; ++i) {
    uint8_t color[4] = {};
    color[i] = 255;
    release();
    const int32_t rc = scePadSetLightBar(g_pad, color);
    const State s = ask("Light\n\nWhat color is the light of the pad?\n\nSQUARE    red\nTRIANGLE  green\nCROSS     blue\nCIRCLE    another, or I cannot see it", kAny);
    say("sce.note      light: byte %d is 255: rc 0x%08x, the person says: %s", i, unsigned(rc), answer(s.buttons(), "red", "green", "blue", "other"));
  }
  scePadResetLightBar(g_pad);
  for (int i = 0; i < 2; ++i) {
    const State go = ask("Vibration\n\nHold the pad in both hands and press CROSS.", kCross);
    if (!go.buttons()) { say("sce.note      motor: byte %d: no answer", i); continue; }
    release();
    uint8_t motors[4] = {};
    motors[i] = 255;
    const int32_t rc = scePadSetVibration(g_pad, motors);
    usleep(1500000);
    motors[i] = 0;
    scePadSetVibration(g_pad, motors);
    const State s = ask("Vibration\n\nWhere was it?\n\nSQUARE    in the LEFT hand (strong, low)\nCIRCLE    in the RIGHT hand (light, fast)\nTRIANGLE  I cannot tell\nCROSS     nothing", kAny);
    say("sce.note      motor: byte %d is 255: rc 0x%08x, the person says: %s", i, unsigned(rc), answer(s.buttons(), "left", "cannot tell", "nothing", "right"));
  }
}

// The parameters of the dialog, as orbdata has them.
struct ImeParam {
  int32_t user;
  uint32_t type;
  uint64_t languages;
  uint32_t enter, method;
  void* filter;
  uint32_t option, most;
  char16_t* text;
  float x, y;
  uint32_t horizontal, vertical;
  const char16_t *placeholder, *title;
  uint64_t reserved[2];
};
static_assert(sizeof(ImeParam) == 0x60);

void dialog() {
  const int32_t module = sceSysmoduleLoadModule(0x0096), common = sceCommonDialogInitialize();
  say("sce.note      ime: module 0x%08x, common dialog 0x%08x", unsigned(module), unsigned(common));
  if (module != 0) return;
  static char16_t text[32];
#ifdef SS_DIALOG_ONLY
  // Only which of the two buttons enters a letter (orb-misc.11).
  static const char16_t* const titles[] = {u"Press CROSS once. If a letter appears, press R2"};
  static const char* const what[] = {"cross"};
#else
  static const char16_t* const titles[] = {u"1: type a letter and CONFIRM", u"2: CANCEL with circle"};
  static const char* const what[] = {"confirm", "cancel"};
#endif
  for (int i = 0; i < int(std::size(what)); ++i) {
    memset(text, 0, sizeof text);
    ImeParam p = {};
    p.user = g_user;
    p.most = 16;
    p.text = text;
    p.title = titles[i];
    release();
    draw(std::size(what) == 1 ? "Press CROSS once." : i == 0 ? "Keyboard 1/2\n\nType a letter and CONFIRM (R2)." : "Keyboard 2/2\n\nCANCEL the keyboard (CIRCLE).");
    int32_t rc = -1;
    for (int n = 0; n < 25 && (rc = sceImeDialogInit(&p, nullptr)) != 0; ++n) usleep(200000);
    say("sce.note      ime: %s: init 0x%08x", what[i], unsigned(rc));
    if (rc != 0) continue;
    int32_t status = -1;
    for (const uint64_t end = now() + 90000000; now() < end; usleep(10000)) {
      const int32_t s = sceImeDialogGetStatus();
      if (s != status) say("sce.note      ime: %s: status %d at %llu us", what[i], status = s, (unsigned long long)now());
      if (s == 2) break;
      if (sceVideoOutIsFlipPending(g_video) == 0) sceVideoOutSubmitFlip(g_video, g_back ^ 1, 1, ++g_flips);
    }
    uint32_t result[8] = {};
    rc = sceImeDialogGetResult(result);
    size_t typed = 0;
    while (typed < std::size(text) && text[typed]) ++typed;
    say("sce.note      ime: %s: result rc 0x%08x, words %u %u %u %u | %u %u %u %u, %zu characters in the buffer", what[i], unsigned(rc),
        result[0], result[1], result[2], result[3], result[4], result[5], result[6], result[7], typed);
    say("sce.note      ime: %s: term 0x%08x", what[i], sceImeDialogTerm());
  }
}

void stamp() {
  say("stamp    commit %s   package %s   title %s", SS_COMMIT, SS_PACKAGE, SS_TITLE_ID);
  struct { uint64_t size; char text[0x1c]; uint32_t value; } v = {};
  v.size = sizeof v;
  const int32_t rc = sceKernelGetSystemSwVersion(&v);
  v.text[sizeof v.text - 1] = 0;
  if (rc == 0) say("stamp    firmware %s (0x%08x), rc 0", v.text, v.value);
  else say("stamp    firmware UNKNOWN: sceKernelGetSystemSwVersion rc 0x%08x", unsigned(rc));
}

}  // namespace

int main() {
  stamp();
  for (int sig : {SIGSEGV, SIGBUS, SIGILL, SIGFPE}) signal(sig, on_fault);
  step("control", [] { two_fills("sigempty", [](void* out) { return sigemptyset(static_cast<sigset_t*>(out)); }); });
  const int32_t service = sceUserServiceInitialize(nullptr), user = sceUserServiceGetInitialUser(&g_user);
  say("sce.note      user service 0x%08x, initial user 0x%08x", unsigned(service), unsigned(user));
  static bool picture;
  step("video", [] { picture = video(); });
  if (!picture) return 1;
  step("flips", flips);
  step("pad", pad_open);
#ifdef SS_DIALOG_ONLY
  step("dialog", dialog);
  sleep(1);
  return 0;
#endif
  if (g_pad >= 0) {
    step("buttons", buttons);
    step("positions", positions);
    step("light-motors", light_and_motors);
    step("dialog", dialog);
  }
  draw("Done. Thank you.\n\nThe program ends now.");
  sleep(3);
  say("sce.step      done");
  return 0;
}

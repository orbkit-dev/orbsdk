// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Picture, sound and pad on the PlayStation 5 without a GPU (orb-ps5.6, doc-35). It shows one card per picture
// format, with as many white squares as the card's number, and each card beeps through a sound port opened in its
// own way. Then a square follows the left stick, CROSS beeps, and every change of the pad is logged. OPTIONS held
// for a second ends it.
#include <prospero/libSceAudioOut.h>
#include <prospero/libScePad.h>
#include <prospero/libSceSystemService.h>
#include <prospero/libSceUserService.h>
#include <prospero/libSceVideoOut.h>
#include <prospero/libkernel.h>

#include <atomic>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <pthread.h>

// Not in orbabi yet. The arguments are read from libSceVideoOut and its callers on 13.60.
struct BufferAttribute2 {
  uint32_t unknown00;
  uint32_t tiling_mode;
  uint32_t unknown08;
  uint32_t width;
  uint32_t height;
  uint32_t unknown14;
  uint64_t option;
  uint64_t pixel_format;
  uint64_t unknown28;
  uint32_t unknown30;
  uint8_t unknown34[0x1c];
};
static_assert(sizeof(BufferAttribute2) == 0x50);
struct Buffer2 {
  void* data;
  void* metadata;
  void* reserved[2];
};
static_assert(sizeof(Buffer2) == 0x20);
extern "C" void sceVideoOutSetBufferAttribute2(BufferAttribute2* attribute, uint64_t pixel_format, uint32_t tiling_mode,
                                               uint32_t width, uint32_t height, uint64_t option, uint32_t at30, uint64_t at28);
extern "C" int32_t sceVideoOutRegisterBuffers2(int32_t handle, int32_t set, int32_t start, const Buffer2* buffers, int32_t count,
                                               const BufferAttribute2* attribute, int32_t category, void* option);

namespace {

__attribute__((format(printf, 1, 2))) void say(const char* f, ...) {
  char b[512];
  va_list ap;
  va_start(ap, f);
  int n = snprintf(b, sizeof b, "MEDIA ");
  n += vsnprintf(b + n, sizeof b - n - 2, f, ap);
  va_end(ap);
  if (n > (int)sizeof b - 2) n = sizeof b - 2;
  b[n] = '\n';
  b[n + 1] = 0;
  sceKernelDebugOutText(0, b);
}
void hex(const char* tag, const void* p, size_t n) {
  const auto* b = static_cast<const uint8_t*>(p);
  for (size_t o = 0; o < n; o += 32) {
    char t[100];
    int k = 0;
    for (size_t i = o; i < o + 32 && i < n; i++) k += snprintf(t + k, sizeof t - k, "%02x%s", b[i], i % 4 == 3 ? " " : "");
    say("%s +%02zx %s", tag, o, t);
  }
}
size_t written(const uint8_t* p, size_t n, uint8_t fill) {
  while (n && p[n - 1] == fill) n--;
  return n;
}
int64_t now() { return sceKernelGetProcessTime(); }

// --- sound ---------------------------------------------------------------------------------------------------
constexpr int kGrain = 256, kRate = 48000;
struct Sound {
  const char* name;
  bool own_user;  // the user who is logged in, else 0xff
  int32_t format;
  int channels;  // 8: float, else int16_t
  bool volume;
};
constexpr Sound kSounds[] = {
    {"0xff, int16 stereo", false, 1, 2, true},
    {"0xff, float 8 channels", false, 5, 8, true},
    {"own user, int16 stereo", true, 1, 2, true},
    {"0xff, int16 stereo, volume not set", false, 1, 2, false},
};
int32_t g_user = -1;
std::atomic<int> g_sound{0};  // 1 and up: that entry; 0: none; -1: end
std::atomic<bool> g_beep{false};

void port_state(int32_t port) {
  uint8_t state[128];
  memset(state, 0xa5, sizeof state);
  const int32_t rc = sceAudioOutGetPortState(port, state);
  say("audio state 0x%08x, wrote %zu", (unsigned)rc, written(state, sizeof state, 0xa5));
  hex("audio state", state, 32);
}
// Beeps, four in a second. During the moving picture only while CROSS is held.
void play(const Sound& s, int number) {
  const int32_t port = sceAudioOutOpen(s.own_user ? g_user : 0xff, 0, 0, kGrain, kRate, s.format);
  say("sound %d: %s: open 0x%08x", number, s.name, (unsigned)port);
  if (port < 0) {
    while (g_sound == number) sceKernelUsleep(1000);
    return;
  }
  const int32_t volume[8] = {32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768};
  if (s.volume) say("sound %d: volume 0x%08x", number, (unsigned)sceAudioOutSetVolume(port, 0xff, volume));
  alignas(32) static int16_t pcm[kGrain * 2];
  alignas(32) static float wide[kGrain * 8];
  double phase = 0, level = 0;
  const int64_t start = now();
  int32_t rc = 0;
  int grains = 0;
  for (; g_sound == number && rc >= 0; grains++) {
    const bool on = grains < 940 ? grains / 23 % 2 == 0 : g_beep.load();
    for (int i = 0; i < kGrain; i++) {
      level += ((on ? 0.5 : 0) - level) * 0.005;  // no click
      phase += 2 * M_PI * 660 / kRate;
      const double v = sin(phase) * level;
      if (s.channels == 2) pcm[2 * i] = pcm[2 * i + 1] = (int16_t)(v * 32767);
      else for (int k = 0; k < 8; k++) wide[8 * i + k] = (float)v;
    }
    rc = sceAudioOutOutput(port, s.channels == 2 ? (const void*)pcm : wide);
    if (grains == 400) port_state(port);
  }
  say("sound %d: %d grains in %lld us, last output 0x%08x", number, grains, (long long)(now() - start), (unsigned)rc);
  sceAudioOutOutput(port, nullptr);
  say("sound %d: close 0x%08x", number, (unsigned)sceAudioOutClose(port));
}
void* sound(void*) {
  say("audio init 0x%08x", (unsigned)sceAudioOutInit());
  for (int n; (n = g_sound) >= 0;)
    if (n) play(kSounds[n - 1], n);
    else sceKernelUsleep(1000);
  return nullptr;
}

// --- pad -----------------------------------------------------------------------------------------------------
int32_t g_pad = -1;
struct PadHead {
  uint32_t buttons;
  uint8_t lx, ly, rx, ry, l2, r2;
};
bool read_pad(PadHead& h, bool whole) {
  alignas(16) uint8_t raw[512];
  memset(raw, 0xa5, sizeof raw);
  const int32_t rc = scePadReadState(g_pad, raw);
  if (whole) {
    say("pad state 0x%08x, wrote %zu", (unsigned)rc, written(raw, sizeof raw, 0xa5));
    hex("pad", raw, 160);
  }
  if (rc < 0) return false;
  memcpy(&h, raw, sizeof h);
  return true;
}
void open_pad() {
  say("user init 0x%08x", (unsigned)sceUserServiceInitialize(nullptr));
  int32_t rc = sceUserServiceGetInitialUser(&g_user);
  say("user initial 0x%08x, %s", (unsigned)rc, g_user > 0 ? "a user" : "none");
  say("pad init 0x%08x", (unsigned)scePadInit());
  g_pad = scePadOpen(g_user, 0, 0);
  say("pad open(user, 0, 0) 0x%08x", (unsigned)g_pad);
  if (g_pad < 0) return;
  uint8_t info[128];
  memset(info, 0xa5, sizeof info);
  rc = scePadGetControllerInformation(g_pad, info);
  say("pad information 0x%08x, wrote %zu", (unsigned)rc, written(info, sizeof info, 0xa5));
  hex("pad information", info, 64);
}

// --- picture -------------------------------------------------------------------------------------------------
struct Memory {
  uint8_t* at = nullptr;
  int64_t offset = 0;
  size_t size = 0;
};
Memory memory(int32_t type, size_t size) {
  Memory m;
  m.size = (size + 0x1fffff) & ~size_t{0x1fffff};
  int32_t rc = sceKernelAllocateMainDirectMemory(m.size, 0x200000, type, &m.offset);
  void* p = nullptr;
  if (rc == 0) rc = sceKernelMapDirectMemory(&p, m.size, 0x33, 0, m.offset, 0x200000);
  say("memory type 0x%x, 0x%zx bytes: 0x%08x", (unsigned)type, m.size, (unsigned)rc);
  if (rc == 0) m.at = static_cast<uint8_t*>(p);
  return m;
}
void fill(uint32_t* p, int w, int x0, int y0, int x1, int y1, uint32_t c) {
  for (int y = y0; y < y1; y++)
    for (int x = x0; x < x1; x++) p[(size_t)y * w + x] = c;
}
// Bytes R G B A. Left to right: red, green, blue, white, grey, black. A diagonal shows a wrong pitch.
void card(uint32_t* p, int w, int h, int number) {
  const uint32_t bars[6] = {0xff0000ff, 0xff00ff00, 0xffff0000, 0xffffffff, 0xff808080, 0xff000000};
  for (int i = 0; i < 6; i++) fill(p, w, w * i / 6, 0, w * (i + 1) / 6, h, bars[i]);
  fill(p, w, 0, 0, w, h / 5, 0xff400000);
  const int s = h / 12;
  for (int i = 0; i < number; i++) fill(p, w, s + i * s * 2, s / 2, 2 * s + i * s * 2, s / 2 + s, 0xffffffff);
  for (int y = h / 5; y < h; y++) fill(p, w, y, y, y + 6, y + 1, 0xff00ffff);
}

// The screen's pixel layout, doc-35 section 2. The place inside a block is the XOR of a part from x and one from y.
struct Tiler {
  uint16_t x[128], y[128];
  Tiler() {
    // Per address bit: which bits of x and of y it is made of.
    static constexpr uint8_t bits[16][2] = {{0, 0}, {0, 0}, {1, 0}, {2, 0}, {0, 1}, {0, 2}, {0, 4}, {4, 0},
                                            {8, 8}, {16, 16}, {64, 32}, {32, 64}, {0, 8}, {16, 0}, {0, 64}, {64, 0}};
    for (int i = 0; i < 128; i++) {
      x[i] = y[i] = 0;
      for (int b = 0; b < 16; b++) {
        x[i] |= (__builtin_popcount(i & bits[b][0]) & 1) << b;
        y[i] |= (__builtin_popcount(i & bits[b][1]) & 1) << b;
      }
    }
  }
  void operator()(uint8_t* to, const uint32_t* from, int w, int h) const {
    const size_t pitch = (size_t)(w + 127) / 128 * 65536;
    for (int row = 0; row < h; row++, from += w) {
      uint8_t* const line = to + row / 128 * pitch;
      const uint16_t v = y[row & 127];
      for (int c = 0; c < w; c += 4) memcpy(line + (size_t)(c / 128) * 65536 + (x[c & 127] ^ v), from + c, 16);
    }
  }
} const g_tile;

struct Way {
  const char* name;
  uint64_t format;
  int w, h;
};
constexpr Way kWays[] = {
    {"RGBA, 1080p", 0x8000000022000000, 1920, 1080},
    {"BGRA, 1080p", 0x8000000000000000, 1920, 1080},
    {"RGBA, 2160p", 0x8000000022000000, 3840, 2160},
    {"RGBA, 1080p", 0x8000000022000000, 1920, 1080},
};
uint32_t g_canvas[3840 * 2160];

int32_t enroll(int32_t video, const Way& w, uint8_t* const at[2]) {
  BufferAttribute2 a;
  sceVideoOutSetBufferAttribute2(&a, w.format, 0, w.w, w.h, 0, 0, 0);
  const Buffer2 b[2] = {{at[0], nullptr, {}}, {at[1], nullptr, {}}};
  return sceVideoOutRegisterBuffers2(video, 0, 0, b, 2, &a, 0, nullptr);
}
int32_t flip(int32_t video, int index, int64_t arg) {
  const int32_t rc = sceVideoOutSubmitFlip(video, index, 1, arg);
  const int64_t t = now();
  while (rc == 0 && sceVideoOutIsFlipPending(video) > 0) {
    if (now() - t > 1000000) { say("flip %lld still pending after 1 s", (long long)arg); return -1; }
    sceKernelUsleep(200);
  }
  return rc;
}
// A set that is on the screen is refused with 0x80290009, so the screen goes blank first.
void dismiss(int32_t video) {
  const int32_t blank = flip(video, -1, 0);
  const int64_t t = now();
  int32_t rc;
  while ((rc = sceVideoOutUnregisterBuffers(video, 0)) < 0 && now() - t < 1000000) sceKernelUsleep(1000);
  say("blank 0x%08x, unregister 0x%08x after %lld us", (unsigned)blank, (unsigned)rc, (long long)(now() - t));
}

}  // namespace

int main() {
  say("start");
  say("splash 0x%08x", (unsigned)sceSystemServiceHideSplashScreen());
  open_pad();
  pthread_t t;
  pthread_create(&t, nullptr, sound, nullptr);

  const int32_t video = sceVideoOutOpen(0xff, 0, 0, nullptr);
  say("video open(0xff, 0, 0, 0) 0x%08x", (unsigned)video);
  if (video < 0) { g_sound = -1; pthread_join(t, nullptr); return 1; }
  uint8_t raw[256];
  memset(raw, 0xa5, sizeof raw);
  int32_t rc = sceVideoOutGetResolutionStatus(video, raw);
  say("video resolution 0x%08x, wrote %zu", (unsigned)rc, written(raw, sizeof raw, 0xa5));
  hex("video resolution", raw, 64);

  const Memory m = memory(0xc, 2 * 0x2000000);
  const Way* best = nullptr;
  int number = 0;
  for (const Way& w : kWays) {
    number++;
    if (!m.at) break;
    uint8_t* const at[2] = {m.at, m.at + m.size / 2};
    card(g_canvas, w.w, w.h, number);
    if (w.format == 0x8000000000000000)
      for (int i = 0; i < w.w * w.h; i++) {
        const uint32_t v = g_canvas[i];
        g_canvas[i] = (v & 0xff00ff00) | (v >> 16 & 0xff) | (v & 0xff) << 16;
      }
    g_tile(at[1], g_canvas, w.w, w.h);
    const int64_t t0 = now();
    g_tile(at[0], g_canvas, w.w, w.h);
    const int64_t t1 = now();
    rc = enroll(video, w, at);
    say("card %d: %s: register 0x%08x, tiled in %lld us", number, w.name, (unsigned)rc, (long long)(t1 - t0));
    if (rc < 0) continue;
    if (number == 1) say("video flip rate 0x%08x", (unsigned)sceVideoOutSetFlipRate(video, 0));
    const int32_t f = flip(video, 0, number);
    say("card %d: flip 0x%08x", number, (unsigned)f);
    memset(raw, 0xa5, sizeof raw);
    rc = sceVideoOutGetFlipStatus(video, raw);
    if (number == 1) {
      say("video flip status 0x%08x, wrote %zu", (unsigned)rc, written(raw, sizeof raw, 0xa5));
      hex("video flip status", raw, 128);
    }
    if (f == 0) {
      if (!best) best = &w;
      g_sound = number;
      sceKernelUsleep(5000000);
      g_sound = 0;
      sceKernelUsleep(300000);
    }
    dismiss(video);
  }

  if (best) {
    uint8_t* const at[2] = {m.at, m.at + m.size / 2};
    say("moving picture: %s: register 0x%08x", best->name, (unsigned)enroll(video, *best, at));
    g_sound = 1;
    PadHead h{}, last{};
    read_pad(h, true);
    const int64_t start = now();
    int64_t options = 0, drawing = 0, tiling = 0;
    int lines = 0;
    for (int frame = 0; now() - start < 90000000; frame++) {
      g_beep = h.buttons & 0x4000;
      const int64_t t0 = now();
      uint32_t* const p = g_canvas;
      const int w = best->w, hh = best->h;
      if (g_pad >= 0) read_pad(h, false);
      fill(p, w, 0, 0, w, hh, 0xff402010);
      const int x = 200 + h.lx * (w - 500) / 255, y = 100 + h.ly * (hh - 400) / 255;
      fill(p, w, x, y, x + 100, y + 100, 0xff00c0ff);
      for (int bit = 0; bit < 32; bit++)
        fill(p, w, 40 + bit * 56, hh - 100, 40 + bit * 56 + 40, hh - 60, h.buttons >> bit & 1 ? 0xff00ff00 : 0xff606060);
      const int64_t t1 = now();
      drawing += t1 - t0;
      g_tile(at[frame & 1], p, w, hh);
      tiling += now() - t1;
      if (flip(video, frame & 1, 1000 + frame) != 0) break;
      if (frame == 299) say("300 frames in %lld us, drawing %lld us and tiling %lld us each", (long long)(now() - start),
                             (long long)drawing / 300, (long long)tiling / 300);
      const bool moved = h.buttons != last.buttons || abs(h.lx - last.lx) > 60 || abs(h.ly - last.ly) > 60 ||
                         abs(h.rx - last.rx) > 60 || abs(h.ry - last.ry) > 60 || abs(h.l2 - last.l2) > 100 || abs(h.r2 - last.r2) > 100;
      if (moved && lines < 400) {
        lines++;
        say("pad buttons %08x left %3u %3u right %3u %3u l2 %3u r2 %3u", h.buttons, h.lx, h.ly, h.rx, h.ry, h.l2, h.r2);
        last = h;
      }
      if (lines == 1 && h.buttons) { PadHead again; read_pad(again, true); lines++; }
      if (!(h.buttons & 8)) options = 0;
      else if (!options) options = now();
      else if (now() - options > 1000000) break;
    }
    dismiss(video);
  }
  g_sound = -1;
  pthread_join(t, nullptr);
  say("video close 0x%08x", (unsigned)sceVideoOutClose(video));
  say("done");
  return 0;
}

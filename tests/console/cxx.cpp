// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The C++ library: initialisation, exceptions, streams and wide characters.
#include "check.h"

#include <concepts>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <map>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>

namespace {
// Objects with a priority are made before the others, whatever their order in the file.
int made;
struct Numbered { int at = ++made; };
Numbered plain;
__attribute__((init_priority(200))) Numbered prioritised;
std::map<std::string, int> built_before_main = {{"a", 1}, {"b", 2}};

template <std::integral T> T twice(T v) { return v * 2; }

void wide() {
  // One, two, three and four bytes in UTF-8, which is this C library's encoding (decision-27).
  const std::wstring text = L"a\u00e9\u20ac\U0001F600";
  char bytes[32] = {};
  wchar_t back[8] = {};
  check(std::wcstombs(bytes, text.c_str(), sizeof bytes) == 10 && std::mbstowcs(back, bytes, 8) == 4 && text == back,
        "wide characters go to UTF-8 and back");
  char buf[64] = {};
  std::FILE* f = fmemopen(buf, sizeof buf, "w+");
  bool good = f != nullptr;
  if (f) {
    for (const wchar_t c : text) good &= std::fputwc(c, f) == static_cast<wint_t>(c);
    std::rewind(f);
    for (const wchar_t c : text) good &= std::fgetwc(f) == static_cast<wint_t>(c);
    std::fclose(f);
  }
  check(good, "and through a stream");
}
}  // namespace

void test_cxx() {
  check(prioritised.at == 1 && plain.at == 2, "objects are made in the order of their priority");
  check(built_before_main.size() == 2 && twice(21) == 42, "a static map was built before main");
  bool caught = false;
  try { throw std::runtime_error("thrown"); } catch (const std::exception& e) { caught = !std::strcmp(e.what(), "thrown"); }
  check(caught, "an exception is caught by its base");
  int seen = 0;
  std::thread([&] { try { throw 7; } catch (int i) { seen = i; } }).join();
  check(seen == 7, "and in another thread");
  std::ostringstream s;
  s << 3.5 << ' ' << std::hex << 255;
  check(s.str() == "3.5 ff", "ostringstream");
  std::random_device random;
  const unsigned a = random(), b = random(), c = random();
  check(a != b || b != c, "random_device");
  wide();
}

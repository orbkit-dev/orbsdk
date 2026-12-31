// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The C++ half of the module: libc++ and a dynamic initialiser inside it.
#include <algorithm>
#include <string>
#include <vector>

extern "C" volatile int testmod_ctor_runs;
static std::string g_greeting = [] { testmod_ctor_runs += 10; return std::string("constructed"); }();

extern "C" __attribute__((visibility("default"))) int testmod_cxx(char *out, int n)
{
	std::vector<std::string> v{"gamma", "alpha", "beta"};
	std::sort(v.begin(), v.end());
	std::string s = g_greeting + ":" + v[0] + v[1] + v[2];
	s.copy(out, static_cast<size_t>(n - 1));
	out[std::min<size_t>(s.size(), static_cast<size_t>(n - 1))] = 0;
	return static_cast<int>(s.size());
}

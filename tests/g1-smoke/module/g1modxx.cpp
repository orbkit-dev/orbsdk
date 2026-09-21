// The C++ half of the smoke test's module: a global with a dynamic initializer, and libc++ inside a
// module.
//
// SPDX-License-Identifier: MIT
#include <algorithm>
#include <string>
#include <vector>

extern "C" volatile int g1mod_ctor_runs;
static std::string g_greeting = [] { g1mod_ctor_runs += 10; return std::string("constructed"); }();

extern "C" __attribute__((visibility("default"))) int g1mod_cxx(char *out, int n)
{
	std::vector<std::string> v{"gamma", "alpha", "beta"};
	std::sort(v.begin(), v.end());
	std::string s = g_greeting + ":" + v[0] + v[1] + v[2];
	s.copy(out, static_cast<size_t>(n - 1));
	out[std::min<size_t>(s.size(), static_cast<size_t>(n - 1))] = 0;
	return static_cast<int>(s.size());
}

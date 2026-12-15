#pragma once

// A tiny test harness, so the tests build with nothing but clang.

#include <cstdio>
#include <functional>
#include <string>
#include <vector>

namespace test {

struct Case {
    const char* name;
    std::function<void()> body;
};
inline std::vector<Case>& cases() {
    static std::vector<Case> all;
    return all;
}
inline int failures = 0;

struct Register {
    Register(const char* name, std::function<void()> body) { cases().push_back({name, std::move(body)}); }
};

inline void check(bool ok, const char* expression, const char* file, int line, const std::string& detail = {}) {
    if (ok) return;
    ++failures;
    std::printf("    FAILED %s:%d  %s %s\n", file, line, expression, detail.c_str());
}

} // namespace test

#define TEST(name)                                                                                           \
    static void name();                                                                                      \
    static test::Register register_##name(#name, name);                                                      \
    static void name()
#define CHECK(expression) test::check((expression), #expression, __FILE__, __LINE__)
#define CHECK_MSG(expression, detail) test::check((expression), #expression, __FILE__, __LINE__, detail)

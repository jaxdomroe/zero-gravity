#include "test.hpp"

int main() {
    for (const auto& testCase : test::cases()) {
        const int before = test::failures;
        testCase.body();
        std::printf("%s %s\n", test::failures == before ? "ok  " : "FAIL", testCase.name);
    }
    std::printf("\n%zu tests, %d failures\n", test::cases().size(), test::failures);
    return test::failures ? 1 : 0;
}

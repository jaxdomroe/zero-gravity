#include "core/cursor_motion.hpp"
#include "core/typing_pacer.hpp"

#include <cmath>

#include "test.hpp"

TEST(cursor_starts_and_ends_exactly_on_target) {
    const zg::CursorMotion motion({10, 900}, {1400, 33});
    CHECK(motion.at(0).x == 10 && motion.at(0).y == 900);
    CHECK(motion.at(motion.duration()).x == 1400 && motion.at(motion.duration()).y == 33);
    CHECK(motion.at(99).x == 1400);
}

TEST(cursor_glides_instead_of_snapping) {
    const zg::CursorMotion motion({0, 0}, {1000, 0});
    double previous = 0, largest = 0;
    const int frames = static_cast<int>(motion.duration() * 120);
    CHECK(frames > 15);
    for (int i = 1; i <= frames; ++i) {
        const double x = motion.at(i / 120.0).x;
        CHECK(x >= previous);
        largest = std::max(largest, x - previous);
        previous = x;
    }
    CHECK(largest < 1000.0 / frames * 2.2);
}

TEST(cursor_is_quick) {
    CHECK(zg::CursorMotion({0, 0}, {3000, 2000}).duration() <= 0.28);
    CHECK(zg::CursorMotion({5, 5}, {5, 5}).duration() == 0);
}

TEST(cursor_is_still_easy_to_follow) {
    // Even a short hop lasts long enough to be seen moving rather than jumping.
    CHECK(zg::CursorMotion({0, 0}, {8, 0}).duration() >= 0.1);
    CHECK(zg::CursorMotion({0, 0}, {400, 300}).duration() >= 0.2);
}

TEST(typing_is_smooth_and_fast) {
    zg::TypingPacer pacer;
    double total = 0, previous = pacer.next(300);
    for (int left = 299; left > 0; --left) {
        const double delay = pacer.next(left);
        CHECK(std::abs(delay - previous) < 0.003);
        previous = delay;
        total += delay;
    }
    CHECK(total < 2.5);
}

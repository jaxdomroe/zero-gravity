#include "core/window_placement.hpp"

#include "test.hpp"

using namespace zg;

namespace {
const Rect kArea{0, 33, 1470, 956}; // Below the menu bar.
const Rect kWindow{120, 60, 1220, 860};

Rect moved(Rect rect, Offset by) { return {rect.left + by.x, rect.top + by.y, rect.right + by.x, rect.bottom + by.y}; }
} // namespace

TEST(window_is_visible_unless_fully_covered) {
    CHECK(!isCovered(kWindow, {}, kArea));
    CHECK(!isCovered(kWindow, {{0, 33, 1219, 956}}, kArea));
    CHECK(isCovered(kWindow, {{0, 33, 1470, 900}}, kArea));
}

TEST(several_windows_can_cover_one_together) {
    CHECK(isCovered(kWindow, {{0, 33, 700, 956}, {700, 33, 1470, 956}}, kArea));
    CHECK(!isCovered(kWindow, {{0, 33, 700, 956}, {702, 33, 1470, 956}}, kArea));
}

TEST(uncovers_with_a_small_move_next_to_the_dock) {
    const std::vector<Rect> covers{{0, 33, 1470, 906}};
    const auto offset = uncover(kWindow, covers, kArea);
    CHECK(offset.has_value());
    CHECK(offset->x == 0.0);
    CHECK(offset->y == 50.0);
    CHECK(!isCovered(moved(kWindow, *offset), covers, kArea));
}

TEST(uses_the_nearest_gap) {
    const auto offset = uncover(kWindow, {{0, 33, 1240, 956}}, kArea);
    CHECK(offset.has_value());
    CHECK(offset->x == 24.0);
    CHECK(offset->y == 0.0);
}

TEST(reaches_past_a_rounded_corner_when_there_is_no_gap) {
    const auto offset = uncover(kWindow, {{0, 33, 1470, 956}}, kArea);
    CHECK(offset.has_value());
    CHECK(moved(kWindow, *offset).bottom > 956);
    CHECK(moved(kWindow, *offset).right > 1470 || moved(kWindow, *offset).left < 0);
}

TEST(a_full_screen_app_leaves_no_room) {
    CHECK(!uncover(kWindow, {{0, 0, 1470, 956}}, kArea).has_value());
}

namespace {
const Rect kUsable{0, 33, 1470, 906};
bool same(Rect a, Rect b) { return a.left == b.left && a.top == b.top && a.right == b.right && a.bottom == b.bottom; }
} // namespace

TEST(leaves_a_window_that_is_out_of_the_way) {
    const Rect agent{800, 60, 1400, 800};
    CHECK(same(besideUser(agent, {0, 33, 780, 906}, 100, kUsable), agent));
}

TEST(uses_the_free_space_beside_the_user) {
    CHECK(same(besideUser(kWindow, {0, 33, 700, 906}, 100, kUsable), {700, 60, 1470, 860}));
    CHECK(same(besideUser(kWindow, {700, 33, 1470, 906}, 900, kUsable), {0, 60, 700, 860}));
}

TEST(shares_the_display_away_from_the_pointer_when_the_user_fills_it) {
    CHECK(same(besideUser(kWindow, kUsable, 200, kUsable), {735, 60, 1470, 860}));
    CHECK(same(besideUser(kWindow, kUsable, 1300, kUsable), {0, 60, 735, 860}));
}

TEST(fits_into_another_display) {
    CHECK(same(centredIn(kWindow, {1470, 0, 3390, 1080}), {1880, 140, 2980, 940}));
    CHECK(same(centredIn(kWindow, {-800, 0, 0, 600}), {-800, 0, 0, 600}));
}

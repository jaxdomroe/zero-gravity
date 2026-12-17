#include "core/pause_notice.hpp"

#include "test.hpp"

TEST(a_pause_is_announced_once) {
    zg::PauseNotice notice;
    CHECK(!notice.update(0.1, true));
    CHECK(notice.update(0.3, true));
    CHECK(!notice.update(0.4, true));
    CHECK(!notice.update(2.0, true));
}

TEST(talking_again_starts_a_new_pause) {
    zg::PauseNotice notice;
    CHECK(notice.update(0.3, true));
    CHECK(!notice.update(0.0, true));
    CHECK(notice.update(0.3, true));
}

TEST(nothing_to_announce_without_words_waiting) {
    zg::PauseNotice notice;
    CHECK(!notice.update(0.5, false));
    CHECK(!notice.update(3.0, false));
}

TEST(reset_forgets_the_last_pause) {
    zg::PauseNotice notice;
    CHECK(notice.update(0.3, true));
    notice.reset();
    CHECK(notice.update(0.3, true));
}

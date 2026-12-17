#include "core/scroll_settle.hpp"

#include "test.hpp"

TEST(scroll_settles_once_two_looks_agree) {
    zg::ScrollSettle settle("top");
    CHECK(!settle.settled("middle"));
    CHECK(!settle.settled("lower"));
    CHECK(settle.settled("lower"));
}

TEST(scroll_waits_for_a_late_report) {
    zg::ScrollSettle settle("top");
    CHECK(!settle.settled("top"));
    CHECK(!settle.settled("lower"));
    CHECK(settle.settled("lower"));
}

TEST(scroll_with_nothing_to_move_stops_after_a_few_looks) {
    zg::ScrollSettle settle("end");
    CHECK(!settle.settled("end"));
    CHECK(!settle.settled("end"));
    CHECK(settle.settled("end"));
}

TEST(scroll_that_bounces_back_counts_as_unmoved) {
    zg::ScrollSettle settle("end");
    CHECK(!settle.settled("past end"));
    CHECK(!settle.settled("end"));
    CHECK(!settle.settled("end"));
    CHECK(settle.settled("end"));
}

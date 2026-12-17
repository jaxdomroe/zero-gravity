#include "core/display_layout.hpp"

#include "test.hpp"

using namespace zg;

namespace {

DisplayFacts macBook() {
    DisplayFacts d;
    d.id = 1;
    d.name = "Built-in Retina Display";
    d.frame = {0, 0, 1512, 982};
    d.usable = {0, 33, 1512, 982};
    d.builtIn = d.main = true;
    d.inches = 14.2;
    return d;
}

DisplayFacts monitor(const char* name, Rect frame, double inches) {
    DisplayFacts d;
    d.id = 2;
    d.name = name;
    d.frame = frame;
    d.usable = frame;
    d.inches = inches;
    return d;
}

bool has(const std::string& text, const char* part) { return text.find(part) != std::string::npos; }

} // namespace

TEST(numbers_displays_from_left_to_right) {
    std::vector<DisplayFacts> all{macBook(), monitor("Right", {1512, 0, 3432, 1080}, 24), monitor("Left", {-2560, -400, 0, 1040}, 27)};
    orderLeftToRight(all);
    CHECK(all[0].name == "Left");
    CHECK(all[1].name == "Built-in Retina Display");
    CHECK(all[2].name == "Right");
    const std::string text = describeDisplays(all);
    CHECK_MSG(has(text, "3 displays, numbered from left to right"), text);
    CHECK_MSG(has(text, "1. “Left”: 27 inches, 2560×1440 points, left of display 2."), text);
    CHECK_MSG(has(text, "2. “Built-in Retina Display”: the Mac's own built-in screen, 14 inches"), text);
    CHECK_MSG(has(text, "main display with the menu bar"), text);
    CHECK_MSG(has(text, "3. “Right”: 24 inches, 1920×1080 points, right of display 2."), text);
    CHECK_MSG(has(text, "Largest first, by screen size: 1, 3, 2."), text);
}

TEST(a_display_above_comes_first) {
    std::vector<DisplayFacts> all{macBook(), monitor("Above", {-300, -1440, 2260, 0}, 27)};
    orderLeftToRight(all);
    CHECK(all[0].name == "Above");
    const std::string text = describeDisplays(all);
    CHECK_MSG(has(text, "1. “Above”: 27 inches, 2560×1440 points, above display 2."), text);
}

TEST(says_where_the_user_and_the_agent_are_and_what_else_is_open) {
    std::vector<DisplayFacts> all{macBook(), monitor("Studio Display", {1512, 0, 4072, 1440}, 27)};
    all[0].user = "Notes";
    all[0].apps = {"Notes", "Messages"};
    all[1].agent = "Google Chrome";
    all[1].apps = {"Google Chrome", "Slack", "Mail"};
    orderLeftToRight(all);
    const std::string text = describeDisplays(all);
    CHECK_MSG(has(text, "The user is here, in Notes. Also showing: Messages."), text);
    CHECK_MSG(has(text, "Your window is here, in Google Chrome. Also showing: Slack, Mail."), text);
}

TEST(an_empty_display_says_so) {
    std::vector<DisplayFacts> all{macBook(), monitor("Spare", {1512, 0, 3432, 1080}, 0)};
    const std::string text = describeDisplays(all);
    CHECK_MSG(has(text, "2. “Spare”: 1920×1080 points, right of display 1. Nothing open on it."), text);
    // Without every display's size in inches, the space for windows decides.
    CHECK_MSG(has(text, "Largest first, by space for windows: 2, 1."), text);
}

TEST(one_display_needs_no_comparison) {
    const std::string text = describeDisplays({macBook()});
    CHECK_MSG(has(text, "1 display:\n1. “Built-in Retina Display”"), text);
    CHECK(!has(text, "Largest"));
    CHECK(!has(text, "main display"));
}

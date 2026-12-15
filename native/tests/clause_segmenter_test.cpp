#include "core/clause_segmenter.hpp"

#include "test.hpp"

using zg::Clause;
using zg::ClauseSegmenter;

namespace {

/// Feeds the text one character at a time, as a speaker would, then stops listening.
std::vector<std::string> speak(const std::string& text) {
    ClauseSegmenter segmenter;
    std::vector<std::string> heard;
    for (size_t i = 1; i <= text.size(); ++i)
        for (auto& clause : segmenter.update(std::string_view(text).substr(0, i), 0.1)) heard.push_back(clause.text);
    for (auto& clause : segmenter.finish(text)) heard.push_back(clause.text);
    return heard;
}

void expect(const std::string& speech, const std::vector<std::string>& expected) {
    const auto heard = speak(speech);
    std::string detail = "\n      speech: " + speech;
    for (const auto& clause : heard) detail += "\n      heard:  [" + clause + "]";
    CHECK_MSG(heard == expected, detail);
}

} // namespace

TEST(splits_the_headline_example) {
    expect("Open Google Chrome, go to Wikipedia.org, scroll down, and copy the footer.",
           {"Open Google Chrome", "go to Wikipedia.org", "scroll down", "copy the footer."});
}

TEST(splits_without_punctuation) {
    expect("open google chrome go to youtube and search for lofi beats",
           {"open google chrome", "go to youtube", "search for lofi beats"});
    expect("open safari then go to apple.com then scroll to the bottom",
           {"open safari", "go to apple.com", "scroll to the bottom"});
}

TEST(releases_a_clause_before_the_speaker_finishes) {
    ClauseSegmenter segmenter;
    CHECK(segmenter.update("Open Google Chrome,", 0.1).empty());
    CHECK(segmenter.update("Open Google Chrome, go", 0.1).empty()); // Could become "Google" or "good".
    const auto clauses = segmenter.update("Open Google Chrome, go to", 0.1);
    CHECK(clauses.size() == 1 && clauses[0].text == "Open Google Chrome");
    CHECK(clauses.size() == 1 && clauses[0].reason == Clause::Reason::NextAction);
}

TEST(keeps_lists_together) {
    expect("Open Chrome, Safari, and Notes.", {"Open Chrome, Safari, and Notes."});
    expect("Close Mail and Messages", {"Close Mail and Messages"});
}

TEST(keeps_action_pairs_together) {
    expect("Copy and paste the title", {"Copy and paste the title"});
    expect("Select all and copy", {"Select all", "copy"});
}

TEST(keeps_corrections_with_their_instruction) {
    expect("Open Safari. Actually, pause it.", {"Open Safari.", "Actually, pause it."});
    expect("No wait, open Chrome and scroll down", {"No wait, open Chrome", "scroll down"});
    expect("Actually, pause it.", {"Actually, pause it."});
}

TEST(keeps_dictated_text_together) {
    expect("Type I will open the door and close the window", {"Type I will open the door and close the window"});
    expect("Type hello there, call me when you find it and press enter",
           {"Type hello there, call me when you find it", "press enter"});
    expect("Search for how to open a jar and click the first result",
           {"Search for how to open a jar", "click the first result"});
    expect("Write a short paragraph about black holes, and then rename the file to report two.",
           {"Write a short paragraph about black holes", "rename the file to report two."});
}

TEST(does_not_split_inside_a_request) {
    expect("I want you to go to the settings page", {"I want you to go to the settings page"});
    expect("Can you open the file that says read me", {"Can you open the file that says read me"});
}

TEST(a_pause_releases_a_complete_clause) {
    ClauseSegmenter segmenter;
    CHECK(segmenter.update("scroll down", 0.3).empty());
    const auto clauses = segmenter.update("scroll down", 0.7);
    CHECK(clauses.size() == 1 && clauses[0].text == "scroll down" && clauses[0].reason == Clause::Reason::Pause);
    CHECK(segmenter.idle("scroll down"));
    CHECK(segmenter.update("scroll down", 5).empty()); // Never released twice.
    const auto more = segmenter.update("scroll down and then click the blue button", 0.8);
    CHECK(more.size() == 1 && more[0].text == "click the blue button");
}

TEST(a_pause_waits_for_an_unfinished_clause) {
    ClauseSegmenter segmenter;
    CHECK(segmenter.update("open the", 1.0).empty());
    CHECK(segmenter.update("open", 1.0).empty());
    CHECK(segmenter.update("type hello world", 0.7).empty());
    CHECK(segmenter.update("type hello world", 1.0).size() == 1);
}

TEST(handles_text_that_arrives_after_its_word_was_released) {
    ClauseSegmenter segmenter;
    CHECK(segmenter.update("go to Wikipedia", 1.0).size() == 1);
    CHECK(segmenter.update("go to Wikipedia.", 1.2).empty());
    const auto clauses = segmenter.update("go to Wikipedia.org", 1.0);
    CHECK(clauses.size() == 1 && clauses[0].text == "Wikipedia.org");

    segmenter.reset();
    CHECK(segmenter.update("scroll down", 1.0).size() == 1);
    const auto next = segmenter.update("scroll down. Open Notes", 1.0);
    CHECK(next.size() == 1 && next[0].text == "Open Notes");
}

TEST(drops_fillers) {
    expect("Um, so open Notes", {"open Notes"});
    expect("and then", {});
    expect("um uh", {});
    expect("uh", {}); // What is left of a word when the transcript starts over in the middle of it.
    expect("Yes.", {"Yes."});
    expect("Okay", {"okay"});
}

TEST(handles_empty_input) {
    ClauseSegmenter segmenter;
    CHECK(segmenter.update("", 10).empty());
    CHECK(segmenter.finish("").empty());
    CHECK(segmenter.finish("   ").empty());
}

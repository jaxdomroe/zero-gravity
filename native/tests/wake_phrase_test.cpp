#include "core/wake_phrase.hpp"

#include "test.hpp"

using namespace zg;

TEST(recognises_the_wake_phrase) {
    for (const char* speech : {"Hey Zero Gravity", " hey, zero gravity.", "Hey zero-gravity, open Notes", "So I said hey Zero Gravity!", "Hey 0 gravity"})
        CHECK_MSG(findWakePhrase(speech).has_value(), speech);
}

TEST(other_talk_does_not_wake_it) {
    for (const char* speech : {"", "hey", "Hey zero", "Hey zero grav", "zero gravity", "They zero gravity", "a zero gravity chair", "Hey, gravity",
                               "Hey there, zero gravity", "Hey zero. The gravity"})
        CHECK_MSG(!findWakePhrase(speech), speech);
}

TEST(finds_where_the_instruction_starts) {
    const std::string speech = "Well. Hey, Zero Gravity, open Notes";
    const auto end = findWakePhrase(speech);
    CHECK(end && speech.substr(*end) == ", open Notes");
}

TEST(removes_the_wake_phrase_from_an_instruction) {
    CHECK(withoutWakePhrase("Hey Zero Gravity, open Notes.") == "open Notes.");
    CHECK(withoutWakePhrase("Hey Zero Gravity.").empty());
    CHECK(withoutWakePhrase("open Notes") == "open Notes");
    CHECK(withoutWakePhrase("type hey zero gravity") == "type hey zero gravity");
}

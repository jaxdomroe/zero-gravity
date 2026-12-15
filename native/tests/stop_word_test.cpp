#include "core/stop_word.hpp"

#include "test.hpp"

using namespace zg;

TEST(recognises_stop) {
    for (const char* speech : {"Stop.", "stop, stop", "Cancel that!", "Stop what you're doing", "no, stop"}) CHECK_MSG(isStopWord(speech), speech);
}

TEST(longer_sentences_are_not_stop) {
    for (const char* speech : {"stop the music", "cancel my order", "", "don't stop", "full stop", "non-stop"}) CHECK_MSG(!isStopWord(speech), speech);
}

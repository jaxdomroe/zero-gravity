#include "core/stop_word.hpp"

#include <cctype>
#include <set>

namespace zg {

bool isStopWord(const std::string& speech) {
    std::string words;
    for (unsigned char c : speech) {
        if (std::isalpha(c)) words += static_cast<char>(std::tolower(c));
        else if (!words.empty() && words.back() != ' ') words += ' ';
    }
    while (!words.empty() && words.back() == ' ') words.pop_back();
    static const std::set<std::string> phrases = {
        "stop",       "stop it",     "stop that",  "stop now",   "please stop", "stop please", "stop stop", "stop stop stop",
        "no stop",    "wait stop",   "stop wait",  "cancel",     "cancel that", "cancel it",   "halt",      "abort",
        "stop what you re doing", "stop everything"};
    return phrases.contains(words);
}

} // namespace zg

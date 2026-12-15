#include "core/wake_phrase.hpp"

#include <algorithm>
#include <cctype>
#include <vector>

namespace zg {
namespace {

struct Word {
    std::string text; // Lower case.
    size_t end;
};

bool isWordCharacter(char c) {
    const auto byte = static_cast<unsigned char>(c);
    return std::isalnum(byte) || byte >= 0x80;
}

std::vector<Word> split(std::string_view speech) {
    std::vector<Word> words;
    for (size_t i = 0; i < speech.size();) {
        if (!isWordCharacter(speech[i])) {
            ++i;
            continue;
        }
        std::string word;
        for (; i < speech.size() && isWordCharacter(speech[i]); ++i) word += static_cast<char>(std::tolower(static_cast<unsigned char>(speech[i])));
        words.push_back({std::move(word), i});
    }
    return words;
}

/// All three words have to be there: "zero gravity" alone comes up in ordinary conversation.
bool phraseAt(const std::vector<Word>& words, size_t i) {
    if (i + 3 > words.size()) return false;
    const auto& hey = words[i].text;
    const auto& zero = words[i + 1].text;
    return (hey == "hey" || hey == "hay") && (zero == "zero" || zero == "0") && words[i + 2].text == "gravity";
}

} // namespace

std::optional<size_t> findWakePhrase(std::string_view speech) {
    const auto words = split(speech);
    for (size_t i = 0; i < words.size(); ++i)
        if (phraseAt(words, i)) return words[i + 2].end;
    return std::nullopt;
}

std::string withoutWakePhrase(const std::string& speech) {
    const auto words = split(speech);
    if (!phraseAt(words, 0)) return speech;
    const auto rest = std::find_if(speech.begin() + static_cast<std::ptrdiff_t>(words[2].end), speech.end(), isWordCharacter);
    return {rest, speech.end()};
}

} // namespace zg

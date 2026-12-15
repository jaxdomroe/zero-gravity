#include "core/clause_segmenter.hpp"

#include <algorithm>
#include <cctype>
#include <optional>
#include <unordered_set>

namespace zg {
namespace {

using WordSet = std::unordered_set<std::string_view>;

// Pauses, in seconds, after which a clause is considered finished.
constexpr double kPause = 0.55;
constexpr double kDictationPause = 0.9;   // People hesitate more while composing text.
constexpr double kUnfinishedPause = 1.8;  // "Open the ..." - give the speaker time to finish.
constexpr double kWordSettled = 0.4;      // The last word can no longer gain another syllable.

const WordSet kActions = {
    "add",      "archive",  "bookmark", "buy",      "call",     "cancel",   "change",   "check",     "choose",
    "clear",    "click",    "close",    "collapse", "compose",  "copy",     "create",   "cut",       "delete",
    "describe", "download", "drag",     "duplicate", "email",   "empty",    "enter",    "expand",    "export",
    "fill",     "find",     "go",       "hide",     "highlight", "hit",     "install",  "launch",    "lock",
    "log",      "look",     "make",     "maximize", "minimize", "move",     "mute",     "navigate",  "open",
    "order",    "paste",    "pause",    "play",     "press",    "print",    "put",      "quit",      "read",
    "redo",     "refresh",  "reload",   "remove",   "rename",   "reply",    "resize",   "restart",   "run",
    "save",     "scroll",   "search",   "select",   "send",     "set",      "share",    "show",      "sign",
    "skip",     "sort",     "start",    "stop",     "submit",   "summarize", "switch",  "take",      "tap",
    "tell",     "text",     "translate", "turn",    "type",     "uncheck",  "undo",     "unmute",    "upload",
    "visit",    "wait",     "write",    "zoom",     "double-click", "right-click"};

// Actions that are safe to split on even in the middle of text that is being dictated.
const WordSet kInterfaceActions = {"click", "press", "hit",  "tap",  "scroll",       "submit",
                                   "copy",  "save",  "send",  "double-click", "right-click"};

// Clauses opening with these carry free text, which may itself contain words that look like actions.
const WordSet kDictation = {"type", "write", "enter", "search", "reply", "text",  "tell",
                            "email", "send", "compose", "rename", "translate", "find", "look"};

const WordSet kConnectors = {"and", "then", "next", "also", "now", "finally", "afterwards", "plus"};
const WordSet kFillers = {"uh", "um", "er", "hmm", "mm", "mhm", "uhm", "so", "okay", "ok", "well", "please"};
const WordSet kAnswers = {"okay", "ok", "mhm", "please"};

// "Actually, pause it" - these belong to the instruction that follows them.
const WordSet kCorrections = {"actually", "no", "wait", "sorry", "oh", "instead", "never", "nevermind", "mind"};

// A clause never ends on one of these.
const WordSet kDangling = {"a",    "an",   "the",  "to",   "of",   "in",    "on",   "at",   "for",  "from",
                           "with", "into", "and",  "or",   "then", "my",    "your", "this", "that", "about",
                           "by",   "as",   "called", "named", "saying", "says", "is", "are", "its", "titled"};

// Actions that mean nothing without an object.
const WordSet kNeedsObject = {"open",  "go",     "click", "type",  "write",  "search", "press",  "hit",
                              "find",  "create", "make",  "add",   "rename", "move",   "switch", "visit",
                              "set",   "change", "turn",  "send",  "tell",   "enter",  "tap",    "select",
                              "launch", "navigate", "look", "email", "put",  "drag",   "fill",   "show"};

// With these followers an action is unmistakable, even if nothing separates it from the previous words.
bool isUnmistakable(std::string_view action, std::string_view follower) {
    if (action == "go") return follower == "to" || follower == "back";
    if (action == "scroll") return follower == "down" || follower == "up" || follower == "to";
    if (action == "switch" || action == "navigate") return follower == "to";
    if (action == "click") return follower == "on" || follower == "the";
    return false;
}

struct Word {
    std::string text;  // Lower case, no surrounding punctuation.
    size_t begin;      // Byte offset into the transcript.
    char punctuation;  // Trailing , . ? ! ; : or 0.
};

bool isPunctuation(char c) { return c == ',' || c == '.' || c == '?' || c == '!' || c == ';' || c == ':'; }

std::vector<Word> split(std::string_view text, size_t offset) {
    std::vector<Word> words;
    size_t i = offset;
    while (i < text.size()) {
        while (i < text.size() && std::isspace(static_cast<unsigned char>(text[i]))) ++i;
        size_t begin = i;
        while (i < text.size() && !std::isspace(static_cast<unsigned char>(text[i]))) ++i;
        if (begin == i) break;
        std::string_view raw = text.substr(begin, i - begin);
        char punctuation = isPunctuation(raw.back()) ? raw.back() : 0;
        while (!raw.empty() && isPunctuation(raw.back())) raw.remove_suffix(1);
        Word word{{}, begin, punctuation};
        std::transform(raw.begin(), raw.end(), std::back_inserter(word.text),
                       [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        words.push_back(std::move(word));
    }
    return words;
}

bool in(const WordSet& set, const Word& word) { return set.contains(word.text); }

/// Index of the first word that is not a connector or filler.
size_t skipLeadIn(const std::vector<Word>& words, size_t from) {
    while (from < words.size() && (in(kConnectors, words[from]) || in(kFillers, words[from]))) ++from;
    return from;
}

size_t skipCorrections(const std::vector<Word>& words, size_t from) {
    while (from < words.size() && (in(kCorrections, words[from]) || in(kFillers, words[from]))) ++from;
    return from;
}

/// Finds the word that starts the next instruction, if the speaker has moved on to one.
std::optional<size_t> nextInstruction(const std::vector<Word>& words, size_t settled) {
    const size_t start = skipCorrections(words, skipLeadIn(words, 0));
    if (start >= words.size()) return std::nullopt;
    const bool dictation = in(kDictation, words[start]);
    const bool startsWithAction = in(kActions, words[start]);

    for (size_t i = start + 1; i < settled; ++i) {
        // "Open Safari. Actually, ..." - the speaker changed their mind.
        if (!dictation && words[i - 1].punctuation && in(kCorrections, words[i]) && words[i].text != "instead") return i;

        // "and then also ..." - find the action behind any connectors.
        size_t action = i;
        bool hasThen = false;
        while (action < settled && in(kConnectors, words[action])) {
            hasThen |= words[action].text != "and" && words[action].text != "also" && words[action].text != "plus";
            ++action;
        }
        if (action >= settled || !in(kActions, words[action])) {
            i = std::max(i, action > i ? action - 1 : i);
            continue;
        }
        const bool connected = action > i;
        const Word& previous = words[i - 1];
        const std::string_view follower = action + 1 < words.size() ? std::string_view(words[action + 1].text) : "";

        // "copy and paste the title" is one thought: both actions share an object.
        const bool bareAction = i - start == 1 && in(kActions, words[start]) && !previous.punctuation;
        if (bareAction && connected && !hasThen) continue;

        bool boundary;
        if (dictation) {
            boundary = hasThen || ((connected || previous.punctuation) && in(kInterfaceActions, words[action]));
        } else if (connected || previous.punctuation) {
            boundary = true;
        } else {
            boundary = startsWithAction && i - start >= 2 && !in(kDangling, previous) &&
                       isUnmistakable(words[action].text, follower);
        }
        if (boundary) return i;
        i = action;
    }
    return std::nullopt;
}

bool soundsUnfinished(const std::vector<Word>& words) {
    if (words.empty()) return true;
    const Word& last = words.back();
    if (in(kDangling, last) || in(kConnectors, last) || in(kFillers, last)) return true;
    const size_t start = skipLeadIn(words, 0);
    return words.size() - start == 1 && in(kNeedsObject, last);
}

} // namespace

void ClauseSegmenter::attachLeftovers(std::string_view transcript) {
    // Punctuation, or the end of a word, can arrive after its word was released.
    if (consumed_ == 0 || consumed_ >= transcript.size()) return;
    const auto space = [](char c) { return std::isspace(static_cast<unsigned char>(c)) != 0; };
    if (space(transcript[consumed_]) || space(transcript[consumed_ - 1])) return;
    size_t end = consumed_;
    while (end < transcript.size() && isPunctuation(transcript[end])) ++end;
    if (end == transcript.size()) return; // Wait: "." may yet become ".org".
    if (space(transcript[end])) {
        consumed_ = end;
    } else {
        // "wikipedia" was released and turned out to be "wikipedia.org", so repeat the whole word.
        while (consumed_ > 0 && !space(transcript[consumed_ - 1])) --consumed_;
    }
}

std::string ClauseSegmenter::clean(std::string_view text) {
    const auto words = split(text, 0);
    const size_t start = skipLeadIn(words, 0);
    const bool spoken = std::any_of(text.begin(), text.end(),
                                    [](unsigned char c) { return std::isalnum(c) || c >= 0x80; });
    if (!spoken) return {};
    if (start >= words.size()) {
        // Only connectors and fillers. A lone "okay" can still be an answer.
        if (words.size() != 1 || !in(kAnswers, words[0])) return {};
        return words[0].text;
    }
    std::string_view body = text.substr(words[start].begin);
    while (!body.empty() && (std::isspace(static_cast<unsigned char>(body.back())) || body.back() == ',' ||
                             body.back() == ';' || body.back() == ':'))
        body.remove_suffix(1);
    return std::string(body);
}

std::vector<Clause> ClauseSegmenter::update(std::string_view transcript, double silence) {
    std::vector<Clause> clauses;
    attachLeftovers(transcript);
    while (true) {
        const auto words = split(transcript, consumed_);
        if (words.empty()) return clauses;

        // The last word may still be growing ("ty" -> "type") until something follows it.
        const bool lastSettled = words.back().punctuation || silence >= kWordSettled;
        const auto next = nextInstruction(words, words.size() - (lastSettled ? 0 : 1));
        if (!next) break;

        const size_t end = words[*next].begin;
        if (auto text = clean(transcript.substr(consumed_, end - consumed_)); !text.empty())
            clauses.push_back({std::move(text), Clause::Reason::NextAction});
        consumed_ = end;
    }

    const auto words = split(transcript, consumed_);
    const size_t start = skipLeadIn(words, 0);
    double required = kPause;
    if (start < words.size() && in(kDictation, words[start])) required = kDictationPause;
    if (soundsUnfinished(words)) required = kUnfinishedPause;
    if (silence >= required) {
        if (auto text = clean(transcript.substr(consumed_)); !text.empty())
            clauses.push_back({std::move(text), Clause::Reason::Pause});
        consumed_ = transcript.size();
    }
    return clauses;
}

std::vector<Clause> ClauseSegmenter::finish(std::string_view transcript) {
    auto clauses = update(transcript, kWordSettled);
    if (auto text = clean(transcript.substr(std::min(consumed_, transcript.size()))); !text.empty())
        clauses.push_back({std::move(text), Clause::Reason::End});
    consumed_ = transcript.size();
    return clauses;
}

std::string ClauseSegmenter::pending(std::string_view transcript) const {
    return clean(transcript.substr(std::min(consumed_, transcript.size())));
}

bool ClauseSegmenter::idle(std::string_view transcript) const { return split(transcript, consumed_).empty(); }

} // namespace zg

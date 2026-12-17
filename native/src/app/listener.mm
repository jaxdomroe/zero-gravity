#include "app/listener.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <optional>
#include <thread>

#include "app/paths.hpp"
#include "core/stop_word.hpp"
#include "core/wake_phrase.hpp"

namespace zg {
namespace {

/// "Stop" must not wait for the end of a sentence, but "stop the music" needs a moment to continue.
constexpr double kStopWordPause = 0.3;

/// After this long without a word the transcript starts over, to keep it short.
constexpr double kFreshStart = 2.5;

/// How many characters of what is said before the wake phrase are kept: enough to recognise the phrase.
constexpr size_t kOverheard = 60;

void onMain(dispatch_block_t work) { dispatch_async(dispatch_get_main_queue(), work); }

} // namespace

Listener::Listener(Events events)
    : events_(std::move(events)), microphone_([this](std::vector<float> samples) { feed(std::move(samples)); }),
      queue_(dispatch_queue_create("zero-gravity.speech",
                                   dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0))) {}

void Listener::prepare(std::function<void(NSString*)> done) {
    dispatch_async(queue_, ^{
        const std::string problem = transcriber_.load(paths::speechModel().UTF8String);
        NSString* message = problem.empty() ? nil : @(problem.c_str());
        onMain(^{ done(message); });
    });
}

NSString* Listener::waitForWakePhrase(bool wait, bool phrase) {
    dispatch_async(queue_, ^{ phrase_ = phrase; });
    if (wait == waits_) return nil;
    waits_ = wait;
    if (listening_) return nil; // Takes effect once that is over.
    if (!wait) {
        closeMicrophone();
        dispatch_async(queue_, ^{ startOver(false); });
        return nil;
    }
    dispatch_async(queue_, ^{ startOver(true); });
    NSString* problem = microphone_.start();
    if (problem) waits_ = false;
    return problem;
}

void Listener::start() {
    if (listening_) return;
    listening_ = true;
    silence_ = 0;
    dispatch_async(queue_, ^{ startOver(false); });
    if (NSString* problem = microphone_.start()) {
        listening_ = false;
        events_.failed(problem);
    }
}

void Listener::stop() {
    if (!listening_) return;
    listening_ = false;
    closeMicrophone();
    finish();
}

void Listener::abandon() {
    if (!listening_) return;
    listening_ = false;
    closeMicrophone();
    const bool asleep = waits_;
    dispatch_async(queue_, ^{
        startOver(asleep);
        onMain(^{ events_.ended(); });
    });
}

void Listener::closeMicrophone() {
    if (!waits_) microphone_.stop();
}

void Listener::finish() {
    ++finishing_;
    const bool asleep = waits_;
    dispatch_async(queue_, ^{
        transcriber_.finish();
        deliver(segmenter_.finish(instructions()));
        startOver(asleep);
        onMain(^{
            --finishing_;
            events_.ended();
        });
    });
}

void Listener::startOver(bool asleep) {
    transcriber_.reset();
    segmenter_.reset();
    gate_.reset();
    pause_.reset();
    wokenAt_ = 0;
    asleep_ = asleep;
}

std::string Listener::instructions() const {
    const std::string& text = transcriber_.text();
    if (wokenAt_ == 0) return text;
    // The phrase's own punctuation may still be on its way, so go by the space after it.
    const size_t space = text.find(' ', wokenAt_);
    return space == std::string::npos ? std::string() : text.substr(space);
}

void Listener::feed(std::vector<float> samples) {
    __block std::vector<float> audio = std::move(samples);
    dispatch_async(queue_, ^{
        if (asleep_) {
            if (!hearWakePhrase(std::move(audio))) return;
        } else {
            transcriber_.feed(audio.data(), audio.size());
        }
        follow();
    });
}

/// @return true once the phrase has been said.
bool Listener::hearWakePhrase(std::vector<float> samples) {
    const bool wasOpen = gate_.open();
    const std::vector<float> audio = gate_.feed(std::move(samples));
    if (!gate_.open()) {
        if (wasOpen) transcriber_.reset();
        return false;
    }
    transcriber_.feed(audio.data(), audio.size());
    const std::string& heard = transcriber_.text();
    const bool spoken = std::any_of(heard.begin(), heard.end(), [](unsigned char c) { return std::isalnum(c) || c >= 0x80; });
    const auto end = phrase_ ? findWakePhrase(heard) : spoken ? std::optional<size_t>(0) : std::nullopt;
    if (!end) {
        transcriber_.shortenText(kOverheard);
        return false;
    }
    wokenAt_ = *end;
    asleep_ = false;
    onMain(^{
        if (!waits_ || listening_) return; // Switched off, or the talk key was pressed, at this very moment.
        listening_ = true;
        silence_ = 0;
        events_.woke();
    });
    return true;
}

void Listener::follow() {
    const std::string text = instructions();
    const double silence = transcriber_.silence();
    const float level = transcriber_.level();

    if (silence > kStopWordPause && isStopWord(withoutWakePhrase(segmenter_.pending(text)))) {
        startOver(false);
        onMain(^{
            if (listening_ || finishing_ > 0) events_.stopWord();
        });
        return;
    }
    // Before the instruction is cut, which takes a longer pause: the screen can be read in the meantime.
    if (pause_.update(silence, !segmenter_.idle(text)))
        onMain(^{
            if (listening_) events_.paused();
        });
    deliver(segmenter_.update(text, silence));
    if (!transcriber_.text().empty() && silence > kFreshStart && segmenter_.idle(text)) startOver(false);
    onMain(^{
        if (!listening_) return;
        silence_ = silence;
        events_.heard(text, level);
    });
}

void Listener::deliver(std::vector<Clause> clauses) {
    for (Clause& clause : clauses) {
        clause.text = withoutWakePhrase(clause.text);
        if (clause.text.empty()) continue;
        __block Clause ready = std::move(clause);
        onMain(^{
            if (listening_ || finishing_ > 0) events_.instruction(ready);
        });
    }
}

void Listener::play(NSString* path, bool asleep, bool phrase) {
    listening_ = !asleep;
    waits_ = asleep;
    dispatch_async(queue_, ^{
        phrase_ = phrase;
        startOver(asleep);
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        std::vector<float> audio = readAudioFile(path);
        audio.resize(audio.size() + Transcriber::kSampleRate); // A second of quiet at the end.
        constexpr size_t kChunk = Transcriber::kSampleRate / 25;
        const auto start = std::chrono::steady_clock::now();
        for (size_t i = 0; i < audio.size(); i += kChunk) {
            feed({audio.begin() + static_cast<long>(i), audio.begin() + static_cast<long>(std::min(i + kChunk, audio.size()))});
            std::this_thread::sleep_until(start + std::chrono::milliseconds(40 * (i / kChunk + 1)));
        }
        onMain(^{
            if (listening_) {
                listening_ = false;
                finish();
            } else {
                events_.ended();
            }
        });
    });
}

} // namespace zg

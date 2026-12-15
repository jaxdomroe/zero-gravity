#include "app/listener.hpp"

#include <algorithm>
#include <chrono>
#include <thread>

#include "app/paths.hpp"
#include "core/stop_word.hpp"

namespace zg {
namespace {

/// "Stop" must not wait for the end of a sentence, but "stop the music" needs a moment to continue.
constexpr double kStopWordPause = 0.3;

/// After this long without a word the transcript starts over, to keep it short.
constexpr double kFreshStart = 2.5;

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

void Listener::start() {
    if (listening_) return;
    listening_ = true;
    silence_ = 0;
    if (NSString* problem = microphone_.start()) {
        listening_ = false;
        events_.failed(problem);
    }
}

void Listener::stop() {
    if (!listening_) return;
    listening_ = false;
    microphone_.stop();
    finish();
}

void Listener::abandon() {
    if (!listening_) return;
    listening_ = false;
    microphone_.stop();
    dispatch_async(queue_, ^{
        transcriber_.reset();
        segmenter_.reset();
        onMain(^{ events_.ended(); });
    });
}

void Listener::finish() {
    dispatch_async(queue_, ^{
        transcriber_.finish();
        deliver(segmenter_.finish(transcriber_.text()));
        transcriber_.reset();
        segmenter_.reset();
        onMain(^{ events_.ended(); });
    });
}

void Listener::feed(std::vector<float> samples) {
    __block std::vector<float> audio = std::move(samples);
    dispatch_async(queue_, ^{
        transcriber_.feed(audio.data(), audio.size());
        const std::string text = transcriber_.text();
        const double silence = transcriber_.silence();
        const float level = transcriber_.level();

        if (silence > kStopWordPause && isStopWord(segmenter_.pending(text))) {
            transcriber_.reset();
            segmenter_.reset();
            onMain(^{ events_.stopWord(); });
            return;
        }
        deliver(segmenter_.update(text, silence));
        if (!text.empty() && silence > kFreshStart && segmenter_.idle(text)) {
            transcriber_.reset();
            segmenter_.reset();
        }
        onMain(^{
            silence_ = silence;
            events_.heard(text, level);
        });
    });
}

void Listener::deliver(std::vector<Clause> clauses) {
    for (Clause& clause : clauses) {
        __block Clause ready = std::move(clause);
        onMain(^{ events_.instruction(ready); });
    }
}

void Listener::play(NSString* path) {
    listening_ = true;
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
            listening_ = false;
            finish();
        });
    });
}

} // namespace zg

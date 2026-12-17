#pragma once

#import <Foundation/Foundation.h>

#include <functional>
#include <string>

#include "core/clause_segmenter.hpp"
#include "core/pause_notice.hpp"
#include "core/voice_gate.hpp"
#include "speech/microphone.hpp"
#include "speech/transcriber.hpp"

namespace zg {

/// Turns the microphone into instructions while the user is still speaking.
///
/// It can also wait for the wake phrase. Until that is said, nothing that was heard leaves this class: no text, no
/// loudness, not even that somebody is talking.
class Listener {
  public:
    /// All of these are called on the main thread.
    struct Events {
        /// The wake phrase was said. From here on it is as if `start` had been called.
        std::function<void()> woke;
        std::function<void(std::string transcript, float level)> heard;
        std::function<void(Clause clause)> instruction;
        /// The speaker has paused with words not handed over yet, so an instruction is probably about to follow.
        std::function<void()> paused;
        std::function<void()> stopWord;
        std::function<void(NSString* problem)> failed;
        /// Everything said has been handed over. The microphone is closed, or waiting for the wake phrase again.
        std::function<void()> ended;
    };

    explicit Listener(Events events);

    /// Loads the speech model in the background.
    void prepare(std::function<void(NSString* problem)> done);

    /// Sets the microphone up, without opening it, so that listening starts at once. Needs the permission.
    void warmUp() { microphone_.prepare(); }

    /// Whether to keep the microphone open and wait for the wake phrase whenever it is not listening otherwise.
    /// @param phrase  false to wake up at the first word instead, whatever it is.
    /// @return nil, or why the microphone could not be opened.
    NSString* waitForWakePhrase(bool wait, bool phrase = true);
    bool waitsForWakePhrase() const { return waits_; }

    /// Keeps a microphone that stays open for hours working.
    void checkMicrophone() { microphone_.check(); }

    void start();

    /// Stops listening and hands over what is left.
    void stop();

    /// Stops listening and forgets what was said.
    void abandon();

    /// Plays a sound file as if it were spoken into the microphone, in real time. For tests.
    /// @param asleep start out waiting for the wake phrase.
    /// @param phrase  false to wake up at any word, as when always listening.
    void play(NSString* path, bool asleep = false, bool phrase = true);

    bool listening() const { return listening_; }

    /// Seconds since the last word. Main thread only.
    double silence() const { return silence_; }

  private:
    void feed(std::vector<float> samples);
    bool hearWakePhrase(std::vector<float> samples);
    void follow();
    std::string instructions() const;
    void startOver(bool asleep);
    void deliver(std::vector<Clause> clauses);
    void finish();
    void closeMicrophone();

    Events events_;
    Microphone microphone_;
    Transcriber transcriber_;
    ClauseSegmenter segmenter_;
    dispatch_queue_t queue_;

    // Main thread only.
    bool listening_ = false;
    bool waits_ = false;
    int finishing_ = 0; ///< How often it has stopped listening with the last words still on their way.
    double silence_ = 0;

    // Speech queue only.
    bool asleep_ = false;
    bool phrase_ = true; ///< Waking up takes the wake phrase, rather than any word.
    VoiceGate gate_{Transcriber::kSampleRate};
    PauseNotice pause_;
    size_t wokenAt_ = 0; ///< Where the wake phrase ends in the transcript. What comes before it is nobody's business.
};

} // namespace zg

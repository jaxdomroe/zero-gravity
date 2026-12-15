#pragma once

#import <Foundation/Foundation.h>

#include <functional>
#include <string>

#include "core/clause_segmenter.hpp"
#include "speech/microphone.hpp"
#include "speech/transcriber.hpp"

namespace zg {

/// Turns the microphone into instructions while the user is still speaking.
class Listener {
  public:
    /// All of these are called on the main thread.
    struct Events {
        std::function<void(std::string transcript, float level)> heard;
        std::function<void(Clause clause)> instruction;
        std::function<void()> stopWord;
        std::function<void(NSString* problem)> failed;
        /// Everything said has been handed over and the microphone is closed.
        std::function<void()> ended;
    };

    explicit Listener(Events events);

    /// Loads the speech model in the background.
    void prepare(std::function<void(NSString* problem)> done);

    /// Sets the microphone up, without opening it, so that listening starts at once. Needs the permission.
    void warmUp() { microphone_.prepare(); }

    void start();

    /// Closes the microphone and hands over what is left.
    void stop();

    /// Closes the microphone and forgets what was said.
    void abandon();

    /// Plays a sound file as if it were spoken into the microphone, in real time. For tests.
    void play(NSString* path);

    bool listening() const { return listening_; }

    /// Seconds since the last word. Main thread only.
    double silence() const { return silence_; }

  private:
    void feed(std::vector<float> samples);
    void deliver(std::vector<Clause> clauses);
    void finish();

    Events events_;
    Microphone microphone_;
    Transcriber transcriber_;
    ClauseSegmenter segmenter_;
    dispatch_queue_t queue_;
    bool listening_ = false;
    double silence_ = 0;
};

} // namespace zg

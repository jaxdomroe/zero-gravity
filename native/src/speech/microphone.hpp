#pragma once

#import <AVFoundation/AVFoundation.h>

#include <functional>
#include <memory>
#include <vector>

namespace zg {

/// Delivers microphone audio as 16 kHz mono samples. The microphone is only open between `start` and `stop`.
class Microphone {
  public:
    using Handler = std::function<void(std::vector<float> samples)>;

    /// @param handler called on an audio thread.
    explicit Microphone(Handler handler);
    ~Microphone();

    /// Makes the next `start` quicker. Needs the Microphone permission, does not open the microphone.
    void prepare();

    /// @return nil, or why the microphone could not be opened.
    NSString* start();
    void stop();

    /// Opens the microphone again if it has gone silent or is no longer the one chosen in System Settings. That happens
    /// when it stays open for hours: the Mac sleeps, headphones come and go. Call now and then from the main thread.
    void check();

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

/// Reads a whole audio file as 16 kHz mono samples.
std::vector<float> readAudioFile(NSString* path);

} // namespace zg

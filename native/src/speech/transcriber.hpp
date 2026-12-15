#pragma once

#include <memory>
#include <string>

namespace zg {

/// Live speech-to-text with NVIDIA Parakeet Unified 0.6B, running entirely on this Mac's Neural Engine.
///
/// The model sees 160 ms of new audio at a time plus 160 ms of look-ahead, so words appear about a third of a
/// second after they are spoken. Text is only ever appended, never revised, which is what makes it safe to act
/// on while the user is still talking. Not thread-safe: use it from one queue.
class Transcriber {
  public:
    static constexpr int kSampleRate = 16000;

    Transcriber();
    ~Transcriber();

    /// Loads the model. The first load on a Mac takes a while because macOS compiles it for the Neural Engine.
    /// @return an empty string, or a description of what went wrong.
    std::string load(const std::string& modelDirectory);

    /// Adds 16 kHz mono audio and transcribes as much of it as possible.
    void feed(const float* samples, size_t count);

    /// Transcribes the audio still being held back as look-ahead. Call `reset` before feeding again.
    void finish();

    /// Starts a new transcript.
    void reset();

    /// Forgets all but the last characters of the text, without interrupting the transcription.
    void shortenText(size_t length);

    /// Everything heard since the last `reset`.
    const std::string& text() const;

    /// Seconds since the speaker stopped talking.
    double silence() const;

    /// Current microphone loudness, 0 to 1.
    float level() const;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>

namespace zg {

/// Measures how long the microphone has been quiet, adapting to the background noise of the room.
class QuietDetector {
  public:
    /// @param aboveNoise how many times louder than the background something has to be to count as sound.
    explicit QuietDetector(int sampleRate, float aboveNoise = 3)
        : sampleRate_(sampleRate), blockSize_(sampleRate / 50), aboveNoise_(aboveNoise) {}

    void feed(const float* samples, size_t count) {
        for (size_t i = 0; i < count; ++i) {
            energy_ += samples[i] * samples[i];
            if (++filled_ == blockSize_) endBlock();
        }
    }

    /// Seconds since there was last sound that could be speech.
    double quiet() const { return static_cast<double>(quietBlocks_) * blockSize_ / sampleRate_; }

    /// Loudness of the last 20 ms, 0 to 1 - for showing the user that they are being heard.
    float level() const { return level_; }

    void reset() { quietBlocks_ = 0; }

  private:
    void endBlock() {
        const float rms = std::sqrt(energy_ / static_cast<float>(blockSize_));
        energy_ = 0;
        filled_ = 0;
        // The floor drops at once and creeps up slowly, so it settles on the noise between words.
        floor_ = rms < floor_ ? rms : std::min(floor_ * 1.01f + 1e-6f, 0.05f);
        quietBlocks_ = rms > std::max(floor_ * aboveNoise_, 0.003f) ? 0 : quietBlocks_ + 1;
        level_ = std::clamp((20.0f * std::log10(rms + 1e-6f) + 55.0f) / 40.0f, 0.0f, 1.0f);
    }

    const int sampleRate_;
    const size_t blockSize_;
    const float aboveNoise_;
    size_t filled_ = 0;
    size_t quietBlocks_ = 0;
    float energy_ = 0, floor_ = 0.01f, level_ = 0;
};

} // namespace zg

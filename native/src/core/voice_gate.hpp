#pragma once

#include <cstddef>
#include <utility>
#include <vector>

#include "core/quiet_detector.hpp"

namespace zg {

/// Holds audio back while nobody is making a sound, so that waiting for the wake phrase costs next to nothing.
class VoiceGate {
  public:
    explicit VoiceGate(int sampleRate)
        : quiet_(sampleRate, kAboveNoise), leadIn_(static_cast<size_t>(sampleRate * kLeadIn)) {}

    /// @return the audio that is worth transcribing. Starts a little before the sound that opened the gate.
    std::vector<float> feed(std::vector<float> samples) {
        quiet_.feed(samples.data(), samples.size());
        const bool wasOpen = open_;
        open_ = quiet_.quiet() < kClosesAfter;
        if (open_ && wasOpen) return samples;
        recent_.insert(recent_.end(), samples.begin(), samples.end());
        if (open_) return std::exchange(recent_, {});
        if (recent_.size() > leadIn_) recent_.erase(recent_.begin(), recent_.end() - static_cast<std::ptrdiff_t>(leadIn_));
        return {};
    }

    bool open() const { return open_; }

    /// Forgets the audio it still has.
    void reset() {
        recent_.clear();
        open_ = false;
    }

  private:
    static constexpr float kAboveNoise = 2;      ///< Opening for nothing is cheap. Missing the phrase is not.
    static constexpr double kLeadIn = 0.5;       ///< Seconds. The "h" of "hey" is too soft to open the gate.
    static constexpr double kClosesAfter = 1.2;  ///< Seconds. Longer than a pause within the phrase.

    QuietDetector quiet_;
    const size_t leadIn_;
    std::vector<float> recent_;
    bool open_ = false;
};

} // namespace zg

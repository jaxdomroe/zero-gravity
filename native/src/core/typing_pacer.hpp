#pragma once

#include <algorithm>
#include <cstddef>

namespace zg {

/// Decides how fast to type so that text flows at an even pace while the agent is still composing it.
///
/// Typing speeds up when a lot of text is waiting and eases off as the buffer runs low, which hides the
/// bursts in which text arrives. Changes in speed are smoothed so they are not visible.
class TypingPacer {
  public:
    /// @param backlog characters still waiting to be typed.
    /// @return        seconds to wait before typing the next one.
    double next(size_t backlog) {
        const double target = std::clamp(45.0 + 1.4 * static_cast<double>(backlog), kSlowest, kFastest);
        speed_ += (target - speed_) * 0.12;
        return 1.0 / speed_;
    }

    void reset() { speed_ = kSlowest; }

  private:
    static constexpr double kSlowest = 60, kFastest = 260; // Characters per second.
    double speed_ = kSlowest;
};

} // namespace zg

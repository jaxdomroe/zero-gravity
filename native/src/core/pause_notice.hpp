#pragma once

namespace zg {

/// Notices, once per pause, that the speaker has probably finished a thought.
///
/// It comes well before the pause that ends an instruction, so the agent can start reading the screen while the
/// last words are still being turned into an instruction, instead of afterwards.
class PauseNotice {
  public:
    /// Seconds of silence after which a pause is worth announcing. Shorter than any pause that ends an instruction.
    static constexpr double kAfter = 0.25;

    /// @param silence seconds since the most recent word.
    /// @param pending whether words have been heard that were not handed over yet.
    /// @return true the first time in each pause that it is worth announcing.
    bool update(double silence, bool pending) {
        if (silence < kAfter) {
            announced_ = false; // Talking again: the next pause is a new one.
            return false;
        }
        if (announced_ || !pending) return false;
        announced_ = true;
        return true;
    }

    void reset() { announced_ = false; }

  private:
    bool announced_ = false;
};

} // namespace zg

#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace zg {

/// One self-contained instruction cut out of live speech.
struct Clause {
    enum class Reason {
        NextAction, ///< The speaker moved on to another action, so this one is complete.
        Pause,      ///< The speaker paused.
        End,        ///< Listening stopped.
    };
    std::string text;
    Reason reason;
};

/// Splits a growing transcript into instructions while the user is still talking.
///
/// "Open Chrome, go to wikipedia.org, scroll down" becomes three clauses, and the first one is released as
/// soon as "go to" is heard. The transcript passed in must only ever grow (the streaming recogniser never
/// rewrites what it has already said); call `reset` when a new transcript starts.
class ClauseSegmenter {
  public:
    /// @param transcript everything heard since the last `reset`.
    /// @param silence    seconds since the most recent word.
    std::vector<Clause> update(std::string_view transcript, double silence);

    /// Releases whatever is left because no more audio is coming.
    std::vector<Clause> finish(std::string_view transcript);

    void reset() { consumed_ = 0; }

    /// True when every word heard so far has been released.
    bool idle(std::string_view transcript) const;

    /// What has been heard but not released yet, cleaned up.
    std::string pending(std::string_view transcript) const;

    /// Strips surrounding connectors, fillers and punctuation: "and then, open Notes," -> "open Notes".
    static std::string clean(std::string_view text);

  private:
    void attachLeftovers(std::string_view transcript);

    size_t consumed_ = 0;
};

} // namespace zg

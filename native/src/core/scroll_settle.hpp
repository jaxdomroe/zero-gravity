#pragma once

#include <string>
#include <utility>

namespace zg {

/// Decides when a scroll has come to rest, from cheap marks of where the content is.
///
/// Pages report their new position a little later than they show it, so one look right after the scroll is not
/// enough. Content that moved is at rest once two looks in a row agree. Content that has not moved at all gets a
/// few more looks, in case its report is late, but not many: often there is simply nothing left to scroll.
class ScrollSettle {
  public:
    /// @param before the mark taken just before scrolling.
    explicit ScrollSettle(std::string before) : before_(std::move(before)), last_(before_) {}

    /// Takes the next mark. @return true once the scroll has settled.
    bool settled(const std::string& now) {
        const bool same = now == last_;
        last_ = now;
        if (now != before_) {
            unchanged_ = 0;
            return same;
        }
        // Back where it started after moving (a bounce), or never moved.
        return ++unchanged_ >= kUnmovedLooks;
    }

  private:
    static constexpr int kUnmovedLooks = 3;

    std::string before_, last_;
    int unchanged_ = 0;
};

} // namespace zg

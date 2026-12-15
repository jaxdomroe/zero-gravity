#pragma once

namespace zg {

struct Point {
    double x = 0, y = 0;
};

/// The route the agent's cursor takes: it speeds up, slows down and arcs slightly, the way a hand does, and
/// always ends exactly on the target.
class CursorMotion {
  public:
    CursorMotion() = default;
    CursorMotion(Point from, Point to);

    /// Seconds the movement takes. Longer distances are covered faster, so it never drags.
    double duration() const { return duration_; }
    Point at(double seconds) const;

  private:
    Point from_, to_, control_;
    double duration_ = 0;
};

} // namespace zg

#include "core/cursor_motion.hpp"

#include <algorithm>
#include <cmath>

namespace zg {

CursorMotion::CursorMotion(Point from, Point to) : from_(from), to_(to) {
    const double dx = to.x - from.x, dy = to.y - from.y;
    const double distance = std::hypot(dx, dy);
    if (distance < 1) {
        control_ = to;
        return;
    }
    // About a third quicker than a relaxed hand: the user can still follow it, and each action waits less for it.
    duration_ = std::clamp(0.07 + 0.04 * std::log2(1 + distance / 20), 0.10, 0.28);
    // Bend upwards on screen whichever way the cursor travels; a constant side would look mechanical.
    const double bend = std::min(distance * 0.12, 60.0) * (dx >= 0 ? 1 : -1);
    control_ = {from.x + dx / 2 + dy / distance * bend, from.y + dy / 2 - dx / distance * bend};
}

Point CursorMotion::at(double seconds) const {
    if (seconds >= duration_) return to_;
    const double t = std::max(seconds, 0.0) / duration_;
    const double s = t * t * t * (10 + t * (6 * t - 15)); // Minimum jerk: starts and ends at rest.
    const double a = (1 - s) * (1 - s), b = 2 * s * (1 - s), c = s * s;
    return {a * from_.x + b * control_.x + c * to_.x, a * from_.y + b * control_.y + c * to_.y};
}

} // namespace zg

#include "core/window_placement.hpp"

#include <algorithm>
#include <cmath>

namespace zg {
namespace {

constexpr double kSliver = 4;          ///< How much of the window to show, in points.
constexpr double kPastCorner = 40;     ///< How far to reach past a rounded corner, so that our own is out of the way.

/// Splits an area along the edges of all covers and returns the pieces that none of them hides.
std::vector<Rect> gaps(const Rect& area, const std::vector<Rect>& covers) {
    std::vector<double> xs{area.left, area.right}, ys{area.top, area.bottom};
    for (const Rect& cover : covers) {
        for (double x : {cover.left, cover.right})
            if (x > area.left && x < area.right) xs.push_back(x);
        for (double y : {cover.top, cover.bottom})
            if (y > area.top && y < area.bottom) ys.push_back(y);
    }
    std::sort(xs.begin(), xs.end());
    std::sort(ys.begin(), ys.end());
    std::vector<Rect> pieces;
    for (size_t i = 0; i + 1 < xs.size(); ++i)
        for (size_t j = 0; j + 1 < ys.size(); ++j) {
            const Rect piece{xs[i], ys[j], xs[i + 1], ys[j + 1]};
            if (piece.right - piece.left < 1 || piece.bottom - piece.top < 1) continue;
            const double x = (piece.left + piece.right) / 2, y = (piece.top + piece.bottom) / 2;
            const bool hidden = std::any_of(covers.begin(), covers.end(), [&](const Rect& cover) {
                return x > cover.left && x < cover.right && y > cover.top && y < cover.bottom;
            });
            if (!hidden) pieces.push_back(piece);
        }
    return pieces;
}

/// How far to move [low, high] along one axis so that it overlaps [from, to] by a sliver.
double reach(double low, double high, double from, double to) {
    const double sliver = std::min(kSliver, to - from);
    if (high < from + sliver) return from + sliver - high;
    if (low > to - sliver) return to - sliver - low;
    return 0;
}

constexpr double kEnoughWidth = 600;  ///< Narrower than this, most apps and websites become awkward.
constexpr double kSmallOverlap = 0.2; ///< Share of the agent's window that may lie over the user's.

double area(const Rect& r) { return std::max(0.0, r.right - r.left) * std::max(0.0, r.bottom - r.top); }

Rect overlap(const Rect& a, const Rect& b) {
    return {std::max(a.left, b.left), std::max(a.top, b.top), std::min(a.right, b.right), std::min(a.bottom, b.bottom)};
}

/// Shrinks a window if it does not fit and moves it no further than necessary.
Rect fit(const Rect& window, const Rect& into) {
    const double width = std::min(window.right - window.left, into.right - into.left);
    const double height = std::min(window.bottom - window.top, into.bottom - into.top);
    const double left = std::clamp(window.left, into.left, into.right - width);
    const double top = std::clamp(window.top, into.top, into.bottom - height);
    return {left, top, left + width, top + height};
}

} // namespace

Rect besideUser(const Rect& window, const Rect& user, double pointerX, const Rect& usable) {
    const bool onDisplay = area(overlap(window, usable)) > 0.98 * area(window);
    if (onDisplay && area(overlap(window, user)) <= kSmallOverlap * area(window)) return window;
    const double left = user.left - usable.left, right = usable.right - user.right;
    if (area(user) > 0 && std::max(left, right) >= kEnoughWidth) {
        Rect free = usable;
        if (left > right) free.right = user.left;
        else free.left = user.right;
        return fit(window, free);
    }
    const double width = std::min(usable.right - usable.left, std::max((usable.right - usable.left) / 2, kEnoughWidth));
    Rect half = usable;
    if (pointerX < (usable.left + usable.right) / 2) half.left = usable.right - width;
    else half.right = usable.left + width;
    return fit(window, half);
}

Rect centredIn(const Rect& window, const Rect& usable) {
    const double width = std::min(window.right - window.left, usable.right - usable.left);
    const double height = std::min(window.bottom - window.top, usable.bottom - usable.top);
    const double left = std::floor((usable.left + usable.right - width) / 2);
    const double top = std::floor((usable.top + usable.bottom - height) / 2);
    return {left, top, left + width, top + height};
}

bool isCovered(const Rect& window, const std::vector<Rect>& covers, const Rect& area) {
    const Rect visible{std::max(window.left, area.left), std::max(window.top, area.top), std::min(window.right, area.right),
                       std::min(window.bottom, area.bottom)};
    if (visible.right - visible.left < 1 || visible.bottom - visible.top < 1) return true;
    return gaps(visible, covers).empty();
}

std::optional<Offset> uncover(const Rect& window, const std::vector<Rect>& covers, const Rect& area) {
    std::optional<Offset> best;
    auto consider = [&](Offset offset) {
        if (window.top + offset.y < area.top) return; // The title bar cannot go under the menu bar.
        if (!best || std::hypot(offset.x, offset.y) < std::hypot(best->x, best->y)) best = offset;
    };
    for (const Rect& gap : gaps(area, covers))
        consider({reach(window.left, window.right, gap.left, gap.right), reach(window.top, window.bottom, gap.top, gap.bottom)});
    if (best) return best;

    for (const Rect& cover : covers) {
        if (cover.top < area.top) continue; // Full-screen apps have square corners.
        const double down = cover.bottom + kPastCorner - window.bottom;
        consider({cover.right + kPastCorner - window.right, down});
        consider({cover.left - kPastCorner - window.left, down});
    }
    return best;
}

} // namespace zg

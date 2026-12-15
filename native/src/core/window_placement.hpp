#pragma once

#include <optional>
#include <vector>

namespace zg {

struct Rect {
    double left = 0, top = 0, right = 0, bottom = 0;
};

struct Offset {
    double x = 0, y = 0;
};

/// Where the agent's window should go so that it can be seen while the user keeps working.
///
/// Returns `window` unchanged if it is already out of the user's way. Otherwise it goes into the free space beside
/// the user's window, or over the half of the display that the pointer is not in if there is too little.
///
/// @param usable  the display's area without the menu bar and the Dock.
Rect besideUser(const Rect& window, const Rect& user, double pointerX, const Rect& usable);

/// Fits a window into another display, keeping its size if there is room.
Rect centredIn(const Rect& window, const Rect& usable);

/// True if the windows in `covers` together hide all of `window` that is inside `area`.
bool isCovered(const Rect& window, const std::vector<Rect>& covers, const Rect& area);

/// Finds the smallest move that lets a sliver of a covered window show.
///
/// Browsers stop updating pages that nobody can see, and macOS counts a window as seen as soon as a pixel of it
/// is. If the covers leave no gap at all, the space outside their rounded bottom corners is used.
///
/// @param area  the part of the display where windows can go.
/// @return nothing if the covers leave no room, as a full-screen app does.
std::optional<Offset> uncover(const Rect& window, const std::vector<Rect>& covers, const Rect& area);

} // namespace zg

#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "core/window_placement.hpp"

namespace zg {

/// What is known about one display, for telling Claude which is which without a picture of any of them.
struct DisplayFacts {
    uint32_t id = 0; ///< CGDirectDisplayID.
    std::string name;
    Rect frame;  ///< Desktop points, from the top left of the main display.
    Rect usable; ///< Without the menu bar and the Dock.
    bool builtIn = false; ///< The laptop's own screen.
    bool main = false;    ///< The one with the menu bar at the top left of the desktop.
    double inches = 0;    ///< Diagonal. 0 if the display does not say.
    std::vector<std::string> apps; ///< Apps with windows on it, frontmost first.
    std::string user;  ///< The app the user is in, if they are on this display.
    std::string agent; ///< The app the agent works in, if its window is on this display.
};

/// Numbers displays the way people point at them: from left to right, and from top to bottom where they are stacked.
void orderLeftToRight(std::vector<DisplayFacts>& displays);

/// A few lines that say, for each display in the given order, its number, what it is, where it is and what is on it,
/// and which is largest. The numbers are what the agent passes back to choose a display.
std::string describeDisplays(const std::vector<DisplayFacts>& displays);

} // namespace zg

#pragma once

#include <vector>

#include "control/target.hpp"
#include "core/display_layout.hpp"

namespace zg {

/// Every display, numbered from left to right as `describeDisplays` says. Reads no pixels, so it needs no permission.
/// @param user   the app the user is in, to mark the display they are on.
/// @param agent  the window the agent works in, if it is not the user's, to mark its display.
std::vector<DisplayFacts> currentDisplays(pid_t user = 0, const Address& agent = {});

} // namespace zg

#pragma once

#include <functional>

namespace zg::permissions {

enum class Kind { Microphone, Accessibility, ScreenRecording };

bool granted(Kind kind);

/// Shows macOS's own request, or the right page of System Settings if it has been answered before.
void request(Kind kind);

} // namespace zg::permissions

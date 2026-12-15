#pragma once

#include <string>

namespace zg {

/// True if the user wants everything halted at once: "stop", "stop it", "cancel that". Longer sentences that merely
/// begin this way ("stop the music") are ordinary instructions.
bool isStopWord(const std::string& speech);

} // namespace zg

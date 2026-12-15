#pragma once

#include <optional>
#include <string>
#include <string_view>

namespace zg {

/// Looks for "Hey Zero Gravity", however the recogniser spells it.
/// @return the offset right behind it, or nothing if it was not said.
std::optional<size_t> findWakePhrase(std::string_view speech);

/// Removes the phrase from the beginning. People also say it when Zero Gravity is already listening.
std::string withoutWakePhrase(const std::string& speech);

} // namespace zg

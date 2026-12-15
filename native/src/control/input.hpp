#pragma once

#import <ApplicationServices/ApplicationServices.h>

#include <functional>
#include <memory>
#include <string>

namespace zg {

using Cancelled = std::function<bool()>;

/// Marks events made by Zero Gravity, so its own key presses are never mistaken for the user's.
inline constexpr int64_t kEventTag = 0x5A475256;

namespace input {

enum class Button { Left, Right };

/// Clicks with the system pointer and then puts it back where the user left it.
void click(CGPoint point, Button button, int count);

void drag(CGPoint from, CGPoint to, const std::function<void(CGPoint)>& onMove, const Cancelled& cancelled);

/// Scrolls smoothly by a number of pixels. Positive `dy` moves down the page, positive `dx` to the right.
void scroll(CGPoint at, double dx, double dy, double seconds, const Cancelled& cancelled);

/// Presses a shortcut such as "cmd+shift+t", "enter" or "down".
/// @return an empty string, or what is wrong with the shortcut.
std::string press(const std::string& shortcut);

void typeCharacter(NSString* character);

} // namespace input

/// Types text smoothly on its own thread, while more of it is still arriving.
class Typist {
  public:
    Typist();
    ~Typist();

    /// What a line break should do where the text is going.
    enum class LineBreak { Return, ShiftReturn, Space };

    void begin(LineBreak lineBreak);
    void add(NSString* text);

    /// Waits until everything has been typed, or was cancelled.
    void finish(const Cancelled& cancelled);
    void cancel();

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

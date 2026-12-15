#pragma once

#import <ApplicationServices/ApplicationServices.h>

#include <functional>
#include <memory>
#include <string>

#include "control/target.hpp"

namespace zg {

using Cancelled = std::function<bool()>;

/// Marks events made by Zero Gravity, so its own key presses are never mistaken for the user's.
inline constexpr int64_t kEventTag = 0x5A475256;

namespace input {

enum class Button { Left, Right };

/// How events travel. `Direct` ones go straight to a window, even one behind others, and leave the user's pointer
/// alone. A few apps ignore those; `Pointer` borrows the real pointer for a moment and then puts it back.
enum class Route { Direct, Pointer };

void click(const Address& to, CGPoint point, Button button, int count, Route route = Route::Direct);

void drag(const Address& to, CGPoint from, CGPoint end, const std::function<void(CGPoint)>& onMove,
          const Cancelled& cancelled, Route route = Route::Direct);

/// Scrolls smoothly by a number of pixels. Positive `dy` moves down the page, positive `dx` to the right.
void scroll(const Address& to, CGPoint at, double dx, double dy, double seconds, const Cancelled& cancelled);

/// Presses a shortcut such as "cmd+shift+t", "enter" or "down".
/// @param to  the app to press it in, or an empty address for shortcuts that belong to macOS itself.
/// @return an empty string, or what is wrong with the shortcut.
std::string press(const Address& to, const std::string& shortcut);

void typeCharacter(const Address& to, NSString* character);

} // namespace input

/// Types text smoothly on its own thread, while more of it is still arriving.
class Typist {
  public:
    Typist();
    ~Typist();

    /// What a line break should do where the text is going.
    enum class LineBreak { Return, ShiftReturn, Space };

    void begin(const Address& to, LineBreak lineBreak);
    void add(NSString* text);

    /// Waits until everything has been typed, or was cancelled.
    void finish(const Cancelled& cancelled);
    void cancel();

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

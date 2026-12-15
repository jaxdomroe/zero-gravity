#pragma once

#import <CoreGraphics/CoreGraphics.h>

#include <atomic>
#include <functional>
#include <memory>

namespace zg {

/// The agent's own cursor. It floats above everything, ignores the mouse and leaves the user's real pointer
/// alone. All points are global display coordinates with the origin at the top left.
///
/// Safe to call from any thread except where noted.
class CursorOverlay {
  public:
    enum class Mood { Idle, Thinking, Typing };

    CursorOverlay(); ///< Main thread only.
    ~CursorOverlay();

    /// Glides to a point and returns on arrival. Not for the main thread.
    /// @param cancelled checked while moving; the cursor stops where it is when it returns true.
    void glideTo(CGPoint target, const std::function<bool()>& cancelled);

    /// Moves to a point at once, for following a drag.
    void follow(CGPoint point);

    /// Plays the click animation.
    void pulse();

    /// Outlines an area of the screen for a moment.
    void highlight(CGRect area);

    void setMood(Mood mood);
    void show();
    void hide();
    CGPoint position() const;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

#pragma once

#import <AppKit/AppKit.h>

#include <atomic>
#include <functional>

namespace zg {

/// Notices when the user is using their own keyboard and mouse, so the agent can stay out of the way.
/// It only records the time of the last event, never which key was pressed.
class UserActivity {
  public:
    UserActivity(); ///< Main thread only.
    ~UserActivity();

    double secondsSinceLast() const;

    /// Called on the main thread when the user presses Escape in any app.
    std::function<void()> onEscape;

  private:
    std::atomic<double> last_ = 0;
    id monitor_;
};

} // namespace zg

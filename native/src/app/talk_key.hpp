#pragma once

#import <AppKit/AppKit.h>

#include <functional>

namespace zg {

/// The key the user talks with: hold it and speak, or tap it twice to talk hands-free and once more to finish.
/// It is the right Option key, which does nothing by itself, so it cannot get in the way of any app's shortcuts.
class TalkKey {
  public:
    struct Events {
        std::function<void()> begin;
        std::function<void()> end;
        /// Another key was pressed with it, so the user was typing a special character rather than talking.
        std::function<void()> abandon;
    };

    explicit TalkKey(Events events); ///< Main thread only. Needs the Accessibility permission.
    ~TalkKey();

    /// Listening ended some other way.
    void reset() { handsFree_ = false; }

  private:
    void changed(NSEvent* event);
    void otherKey();

    Events events_;
    NSMutableArray* monitors_;
    bool down_ = false, handsFree_ = false;
    double pressedAt_ = 0, tappedAt_ = 0;
};

} // namespace zg

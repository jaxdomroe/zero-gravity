#pragma once

#import <Foundation/Foundation.h>

#include <atomic>
#include <chrono>
#include <functional>

#include "control/accessibility.hpp"
#include "control/desktop.hpp"
#include "control/input.hpp"
#include "control/target.hpp"
#include "control/user_activity.hpp"
#include "ui/cursor_overlay.hpp"

namespace zg {

/// Carries out the agent's commands on this Mac, one at a time and in order.
///
/// It works in its own target app, in plain view, without moving the user's pointer or taking their keyboard.
///
/// Commands that change something answer with the screen as it looks afterwards, so the agent never has to ask.
class Executor {
  public:
    using Reply = std::function<void(NSDictionary* result)>;

    Executor(CursorOverlay& cursor, const UserActivity& activity);

    /// @param reply called on a background queue with `ok` plus either the results or an `error`.
    void run(NSString* method, NSDictionary* parameters, Reply reply);

    /// Aborts the running command and everything queued behind it, immediately.
    void stop();

  private:
    NSDictionary* perform(NSString* method, NSDictionary* parameters);
    /// Waits for the app to react, then describes the window. Without the screen when the command was asked to
    /// leave it out: then only the app and page it is on.
    NSDictionary* screenAfter(NSDictionary* extra = @{});
    NSDictionary* quietResult(NSDictionary* extra);

    NSDictionary* begin();
    NSDictionary* openApp(NSString* name);
    NSDictionary* openURL(NSString* address);
    NSDictionary* press(NSDictionary* parameters);
    NSDictionary* click(NSDictionary* parameters);
    NSDictionary* beginTyping(NSDictionary* parameters);
    NSDictionary* endTyping(NSDictionary* parameters);
    NSDictionary* scroll(NSDictionary* parameters);
    NSDictionary* drag(NSDictionary* parameters);
    NSDictionary* copy(NSDictionary* parameters);
    /// @param display  number from the `displays` command to move the window to, or nil for the one it is on.
    NSDictionary* window(NSString* action, NSNumber* display);
    NSDictionary* waitFor(NSDictionary* parameters);

    /// Works out where `id` or `x`/`y` (screenshot pixels) is, scrolling it into view if necessary.
    NSString* locate(NSDictionary* parameters, CGPoint& point, int* id);
    NSString* pressAt(CGPoint point, int id, input::Button button, int count, input::Route route);
    id focusedElement();

    /// Puts the target window in view, in a moment when the user is not pressing a key.
    void present();

    /// Gets the target window ready to be worked in. If a full-screen app hides it, waits for a pause in what the
    /// user is doing and borrows the screen until the work is finished.
    void prepare();

    /// Gives the user their app back if the target app pushed itself in front of it.
    void keepInFront(pid_t pid);

    CursorOverlay& cursor_;
    const UserActivity& activity_;
    Target target_;
    Accessibility accessibility_{target_};
    Typist typist_;
    Screenshot screenshot_;
    bool presented_ = false; ///< Once per request: if the user then covers the window, that is their choice.
    bool wantsScreen_ = true; ///< False when the running command was asked to answer without the screen.
    pid_t borrowedFrom_ = 0; ///< The app to bring back once the work is finished.
    std::chrono::steady_clock::time_point lastUsed_{};
    dispatch_queue_t queue_;
    std::atomic<uint64_t> generation_ = 0;
    uint64_t current_ = 0; ///< Generation of the running command. Only used on `queue_`.
    Cancelled cancelled_;
};

} // namespace zg

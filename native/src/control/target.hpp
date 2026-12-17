#pragma once

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

#include <optional>
#include <set>
#include <string>

namespace zg {

/// A window that events can be addressed to directly, wherever it is in the stack.
struct Address {
    pid_t pid = 0;
    CGWindowID window = 0;
    CGRect frame{};

    explicit operator bool() const { return pid && window; }
};

/// The app the agent is working in. It can be a different one from the app the user is in: the two then work side
/// by side, like two people, and the user's keyboard focus and pointer stay where they are.
///
/// Use from one thread.
class Target {
  public:
    /// The app being worked in. Falls back to the one the user is in.
    pid_t pid();
    NSRunningApplication* app();
    void choose(pid_t pid);
    bool chosen() const { return pid_ != 0; }

    /// True if the user is in the same app.
    bool inFront();

    id application(); ///< Accessibility element.
    id window();      ///< Accessibility element of the window being worked in, or nil.

    /// The window being worked in.
    Address address();

    /// The window that contains an element, or the topmost one of this app at a point if there is no element.
    Address address(id element, CGPoint point);

    /// Puts the window where the user can watch it: on a display they are not using, or else beside their window.
    /// Their app keeps the keyboard. Does nothing if they are in the same app.
    void present();

    /// Makes the window work while it is behind others: it reacts to the keyboard as if it were in front, and a
    /// browser window that is fully covered is moved just enough to keep its page running.
    /// @return false if the window cannot work from where it is, because a full-screen app hides it completely or
    ///         it is on another desktop.
    bool engage();

    /// Undoes everything `engage` did. Leaves the app alone if the user has switched to it in the meantime.
    void release();

    /// The user had this window put where it is, so `present` leaves it there from now on.
    void stay(CGWindowID window) { stays_.insert(window); }

  private:
    bool uncover(const Address& address);
    void putBack();

    pid_t pid_ = 0;
    Address engaged_;
    std::set<CGWindowID> stays_;

    struct Moved {
        id window;
        CGPoint from, to;
    };
    std::optional<Moved> moved_;
};

/// The app the user is in. Safe to call from any thread.
NSRunningApplication* frontmostApp();

/// Puts an app in front of all others.
bool bringToFront(pid_t pid);

/// Gives an app the keyboard without putting its windows over the others.
void returnKeyboard(pid_t pid);

/// Number of the window behind an Accessibility element, or 0.
CGWindowID windowNumber(id element);

} // namespace zg

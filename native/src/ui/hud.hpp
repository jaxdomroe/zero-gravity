#pragma once

#import <AppKit/AppKit.h>

#include <functional>
#include <memory>

namespace zg {

/// The panel at the bottom of the screen: what was heard, what is being done, answers and questions.
/// It never takes the keyboard away from the app the user is in. Main thread only.
class Hud {
  public:
    Hud();
    ~Hud();

    void listening(bool on);
    void heard(NSString* transcript, float level);

    enum class Activity { None, Thinking, Acting };
    void activity(Activity activity, NSString* label);

    /// Shows something to read for as long as that takes.
    void say(NSString* text);

    /// Shows what went wrong, with an optional button that helps.
    void problem(NSString* text, NSString* button, std::function<void()> action);

    void ask(NSString* title, NSString* detail, std::function<void(bool allow)> answer);
    void closeQuestion();

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

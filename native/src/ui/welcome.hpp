#pragma once

#import <AppKit/AppKit.h>

#include <functional>
#include <memory>
#include <vector>

namespace zg {

/// The app's only window: one row per thing that still has to be allowed, each with a button that does it, and below
/// them what can be switched on and off or chosen.
/// Main thread only.
class Welcome {
  public:
    struct Step {
        NSString* symbol; ///< SF Symbols name.
        NSString* title;
        NSString* why;
        NSString* button;
        std::function<bool()> done;
        std::function<void()> act;
    };

    struct Option {
        NSString* symbol;
        NSString* title;
        NSString* why;
        std::function<bool()> on;
        std::function<void(bool on)> change;
    };

    /// A choice between several things, shown as a pop-up menu.
    struct Pick {
        struct Item {
            NSString* value; ///< nil for the default.
            NSString* label;
        };
        NSString* symbol;
        NSString* title;
        NSString* why;
        std::function<std::vector<Item>()> items; ///< Asked again whenever the window is refreshed.
        std::function<NSString*()> current;       ///< nil for the default.
        std::function<void(NSString* value)> change;
    };

    Welcome(std::vector<Step> steps, std::vector<Option> options, std::vector<Pick> picks = {});
    ~Welcome();

    void show();

    /// Shows changes that were made elsewhere.
    void refresh();

    /// True if a required step is still open.
    bool incomplete() const;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

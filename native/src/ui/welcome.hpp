#pragma once

#import <AppKit/AppKit.h>

#include <functional>
#include <memory>
#include <vector>

namespace zg {

/// The first-run window: one row per thing that still has to be allowed, each with a button that does it.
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

    explicit Welcome(std::vector<Step> steps);
    ~Welcome();

    void show();

    /// True if a required step is still open.
    bool incomplete() const;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

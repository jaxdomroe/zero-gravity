#pragma once

#import <AppKit/AppKit.h>

#include <memory>

namespace zg {

/// The app itself: connects the voice, the agent, the cursor and everything the user sees.
class AppController {
  public:
    AppController();
    ~AppController();

    void start();

    /// Plays recordings as if the user had spoken them and then quits. For end-to-end tests.
    void rehearse(NSArray<NSString*>* recordings);

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zg

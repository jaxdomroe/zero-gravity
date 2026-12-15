#pragma once

#import <Foundation/Foundation.h>

#include <atomic>
#include <functional>

#include "control/accessibility.hpp"
#include "control/desktop.hpp"
#include "control/input.hpp"
#include "ui/cursor_overlay.hpp"

namespace zg {

/// Carries out the agent's commands on this Mac, one at a time and in order.
///
/// Commands that change something answer with the screen as it looks afterwards, so the agent never has to ask.
class Executor {
  public:
    using Reply = std::function<void(NSDictionary* result)>;

    explicit Executor(CursorOverlay& cursor);

    /// @param reply called on a background queue with `ok` plus either the results or an `error`.
    void run(NSString* method, NSDictionary* parameters, Reply reply);

    /// Aborts the running command and everything queued behind it, immediately.
    void stop();

  private:
    NSDictionary* perform(NSString* method, NSDictionary* parameters);
    NSDictionary* screenAfter(NSDictionary* extra = @{});

    NSDictionary* openURL(NSString* address);
    NSDictionary* click(NSDictionary* parameters);
    NSDictionary* beginTyping(NSDictionary* parameters);
    NSDictionary* endTyping(NSDictionary* parameters);
    NSDictionary* scroll(NSDictionary* parameters);
    NSDictionary* drag(NSDictionary* parameters);
    NSDictionary* copy(NSDictionary* parameters);
    NSDictionary* window(NSString* action);
    NSDictionary* waitFor(NSDictionary* parameters);

    /// Works out where `id` or `x`/`y` (screenshot pixels) is, scrolling it into view if necessary.
    NSString* locate(NSDictionary* parameters, CGPoint& point, int* id);
    NSString* pressAt(CGPoint point, int id, input::Button button, int count);
    id focusedElement() const;

    CursorOverlay& cursor_;
    Accessibility accessibility_;
    Typist typist_;
    Screenshot screenshot_;
    dispatch_queue_t queue_;
    std::atomic<uint64_t> generation_ = 0;
    uint64_t current_ = 0; ///< Generation of the running command. Only used on `queue_`.
    Cancelled cancelled_;
};

} // namespace zg

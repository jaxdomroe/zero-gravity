#include "control/user_activity.hpp"

#import <Carbon/Carbon.h>

#include "control/input.hpp"

namespace zg {

UserActivity::UserActivity() {
    const NSEventMask mask = NSEventMaskKeyDown | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskScrollWheel;
    monitor_ = [NSEvent addGlobalMonitorForEventsMatchingMask:mask
                                                      handler:^(NSEvent* event) {
                                                          if (CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUserData) == kEventTag) return;
                                                          last_ = CACurrentMediaTime();
                                                          if (event.type == NSEventTypeKeyDown && event.keyCode == kVK_Escape && onEscape) onEscape();
                                                      }];
}

UserActivity::~UserActivity() {
    if (monitor_) [NSEvent removeMonitor:monitor_];
}

double UserActivity::secondsSinceLast() const { return CACurrentMediaTime() - last_; }

} // namespace zg

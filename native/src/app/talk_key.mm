#include "app/talk_key.hpp"

#import <Carbon/Carbon.h>

namespace zg {
namespace {

constexpr double kTap = 0.3;       ///< Shorter presses are taps.
constexpr double kDoubleTap = 0.4; ///< Longest time between two of them.
constexpr NSUInteger kRightOptionBit = 0x40;  ///< NX_DEVICERALTKEYMASK
constexpr NSUInteger kRightCommandBit = 0x10; ///< NX_DEVICERCMDKEYMASK

} // namespace

TalkKey::TalkKey(Events events) : events_(std::move(events)), monitors_([NSMutableArray array]) {
    auto handle = ^(NSEvent* event) {
        if (event.type == NSEventTypeFlagsChanged) changed(event);
        else otherKey();
    };
    const NSEventMask mask = NSEventMaskFlagsChanged | NSEventMaskKeyDown;
    if (id other = [NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:handle]) [monitors_ addObject:other];
    [monitors_ addObject:[NSEvent addLocalMonitorForEventsMatchingMask:mask
                                                               handler:^(NSEvent* event) {
                                                                   handle(event);
                                                                   return event;
                                                               }]];
}

TalkKey::~TalkKey() {
    for (id monitor in monitors_) [NSEvent removeMonitor:monitor];
}

void TalkKey::changed(NSEvent* event) {
    if (event.keyCode != kVK_RightOption) return;
    const bool pressed = event.modifierFlags & kRightOptionBit;
    if (pressed == down_) return;
    down_ = pressed;
    if (pressed && (event.modifierFlags & kRightCommandBit)) {
        switching_ = true;
        tappedAt_ = 0; // Not the first of two taps.
        events_.switchMode();
        return;
    }
    if (switching_) {
        switching_ = false;
        return;
    }
    const double now = CACurrentMediaTime();
    if (pressed) {
        if (handsFree_) {
            handsFree_ = false;
            down_ = false;
            events_.end();
            return;
        }
        pressedAt_ = now;
        events_.begin();
        return;
    }
    if (now - pressedAt_ >= kTap) {
        events_.end();
        return;
    }
    if (now - tappedAt_ < kDoubleTap + kTap) {
        handsFree_ = true; // Keep listening.
        tappedAt_ = 0;
        return;
    }
    tappedAt_ = now;
    events_.abandon();
}

void TalkKey::otherKey() {
    if (!down_ || handsFree_ || switching_) return;
    down_ = false;
    events_.abandon();
}

} // namespace zg

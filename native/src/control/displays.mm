#include "control/displays.hpp"

#import <AppKit/AppKit.h>

#include <algorithm>
#include <cmath>

#include "control/accessibility.hpp"

namespace zg {
namespace {

constexpr double kSmallestWindow = 80; ///< Smaller windows are palettes and badges rather than something people mean.

Rect flipped(NSRect r, CGFloat mainHeight) { return {NSMinX(r), mainHeight - NSMaxY(r), NSMaxX(r), mainHeight - NSMinY(r)}; }

/// Index of the display a point is on, or of the nearest one.
size_t displayAt(const std::vector<DisplayFacts>& all, CGPoint point) {
    size_t best = 0;
    double nearest = INFINITY;
    for (size_t i = 0; i < all.size(); ++i) {
        const Rect& f = all[i].frame;
        const double dx = std::max({f.left - point.x, 0.0, point.x - f.right}), dy = std::max({f.top - point.y, 0.0, point.y - f.bottom});
        if (std::hypot(dx, dy) < nearest) {
            nearest = std::hypot(dx, dy);
            best = i;
        }
    }
    return best;
}

CGPoint centre(CGRect r) { return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); }

std::string toText(NSString* string) { return string.UTF8String ?: ""; }

} // namespace

std::vector<DisplayFacts> currentDisplays(pid_t user, const Address& agent) {
    __block std::vector<DisplayFacts> all;
    dispatch_block_t measure = ^{
        const CGFloat height = NSScreen.screens.firstObject.frame.size.height;
        for (NSScreen* screen in NSScreen.screens) {
            DisplayFacts display;
            display.id = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
            display.name = toText(screen.localizedName);
            display.frame = flipped(screen.frame, height);
            display.usable = flipped(screen.visibleFrame, height);
            display.builtIn = CGDisplayIsBuiltin(display.id);
            display.main = display.id == CGMainDisplayID();
            const CGSize millimetres = CGDisplayScreenSize(display.id);
            display.inches = std::hypot(millimetres.width, millimetres.height) / 25.4;
            all.push_back(std::move(display));
        }
    };
    if (NSThread.isMainThread) measure();
    else dispatch_sync(dispatch_get_main_queue(), measure);
    if (all.empty()) return all;

    NSArray* stack = CFBridgingRelease(
        CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary* window in stack) { // Frontmost first.
        if ([window[(id)kCGWindowLayer] intValue] != 0 || [window[(id)kCGWindowAlpha] doubleValue] < 0.01) continue;
        const pid_t pid = [window[(id)kCGWindowOwnerPID] intValue];
        if (pid == getpid()) continue;
        CGRect bounds = CGRectZero;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds], &bounds);
        if (bounds.size.width < kSmallestWindow || bounds.size.height < kSmallestWindow) continue;
        // Apps in the Dock only, not the system's own helpers and dialogs.
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (app.activationPolicy != NSApplicationActivationPolicyRegular) continue;
        NSString* owner = app.localizedName;
        if (!owner.length) continue;
        std::vector<std::string>& apps = all[displayAt(all, centre(bounds))].apps;
        if (std::find(apps.begin(), apps.end(), toText(owner)) == apps.end()) apps.push_back(toText(owner));
    }

    if (NSRunningApplication* app = user ? [NSRunningApplication runningApplicationWithProcessIdentifier:user] : nil) {
        id window = axValue(CFBridgingRelease(AXUIElementCreateApplication(user)), @"AXFocusedWindow");
        CGPoint where;
        if (window) {
            where = centre(axFrame(window));
        } else {
            CGEventRef event = CGEventCreate(nullptr);
            where = CGEventGetLocation(event);
            CFRelease(event);
        }
        all[displayAt(all, where)].user = toText(app.localizedName);
    }
    if (agent && agent.pid != user)
        if (NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:agent.pid])
            all[displayAt(all, centre(agent.frame))].agent = toText(app.localizedName);

    orderLeftToRight(all);
    return all;
}

} // namespace zg

#include "control/target.hpp"

#include <dlfcn.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <thread>
#include <vector>

#include "control/accessibility.hpp"
#include "core/window_placement.hpp"

// Long-standing private calls that window managers and automation tools rely on. They are looked up at run time
// so that a macOS version without them costs background control, not the whole app.
namespace {

using zg::Rect;

struct ProcessSerial {
    uint32_t high = 0, low = 0;
};

template <typename Function> Function lookUp(const char* name) {
    static void* skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    void* found = dlsym(RTLD_DEFAULT, name);
    return reinterpret_cast<Function>(found ? found : dlsym(skyLight, name));
}

using PostRecord = OSStatus (*)(ProcessSerial*, uint8_t*);
using SerialForPid = OSStatus (*)(pid_t, ProcessSerial*);
using GetWindow = AXError (*)(AXUIElementRef, CGWindowID*);

/// Tells one process that a window of its own gained or lost the keyboard. Nobody else is told, so the app the
/// user is in keeps receiving what they type.
void tellFocus(const zg::Address& to, bool focused) {
    static const auto post = lookUp<PostRecord>("SLPSPostEventRecordTo");
    static const auto serialFor = lookUp<SerialForPid>("GetProcessForPID");
    ProcessSerial serial;
    if (!post || !serialFor || !to || serialFor(to.pid, &serial) != noErr) return;

    uint8_t record[0xF8] = {};
    record[0x04] = 0xF8; // Size.
    record[0x08] = 0x0D; // App focus changed.
    record[0x8A] = focused ? 1 : 2;
    std::memcpy(record + 0x3C, &to.window, sizeof to.window);
    post(&serial, record);
    if (!focused) return;

    // A press and release outside of the window's content makes it the key window.
    uint8_t press[0xF8] = {};
    press[0x04] = 0xF8;
    press[0x3A] = 0x10;
    std::memset(press + 0x20, 0xFF, 0x10);
    std::memcpy(press + 0x3C, &to.window, sizeof to.window);
    for (uint8_t type : {1, 2}) {
        press[0x08] = type;
        post(&serial, press);
    }
}

void pause(int milliseconds) { std::this_thread::sleep_for(std::chrono::milliseconds(milliseconds)); }

CGRect boundsOf(NSDictionary* window) {
    CGRect bounds = CGRectZero;
    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds], &bounds);
    return bounds;
}

Rect toRect(CGRect r) { return {CGRectGetMinX(r), CGRectGetMinY(r), CGRectGetMaxX(r), CGRectGetMaxY(r)}; }

struct Display {
    Rect whole;
    Rect usable; ///< Without the menu bar and the Dock.
};

/// All displays, measured from the top left of the main one.
std::vector<Display> displays() {
    __block std::vector<Display> all;
    dispatch_block_t measure = ^{
        const CGFloat height = NSScreen.screens.firstObject.frame.size.height;
        auto flipped = [height](NSRect r) { return Rect{NSMinX(r), height - NSMaxY(r), NSMaxX(r), height - NSMinY(r)}; };
        for (NSScreen* screen in NSScreen.screens) all.push_back({flipped(screen.frame), flipped(screen.visibleFrame)});
    };
    if (NSThread.isMainThread) measure();
    else dispatch_sync(dispatch_get_main_queue(), measure);
    return all;
}

/// Index of the display that a point is on.
size_t displayAt(const std::vector<Display>& all, CGPoint point) {
    for (size_t i = 0; i < all.size(); ++i)
        if (point.x >= all[i].whole.left && point.x < all[i].whole.right && point.y >= all[i].whole.top && point.y < all[i].whole.bottom) return i;
    return 0;
}

CGPoint centre(CGRect r) { return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); }

/// Collects the windows in front of one, leaving out see-through ones and our own overlays.
/// @return false if the window is not on screen.
bool windowsAbove(CGWindowID number, std::vector<Rect>& covers) {
    NSArray* stack = CFBridgingRelease(
        CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary* window in stack) { // Frontmost first.
        if ([window[(id)kCGWindowNumber] unsignedIntValue] == number) return true;
        // The Dock and the menu bar span the display but are see-through.
        if ([window[(id)kCGWindowLayer] intValue] >= CGWindowLevelForKey(kCGDockWindowLevelKey)) continue;
        if ([window[(id)kCGWindowAlpha] doubleValue] < 0.99 || [window[(id)kCGWindowOwnerPID] intValue] == getpid()) continue;
        covers.push_back(toRect(boundsOf(window)));
    }
    return false;
}

using SetFront = OSStatus (*)(ProcessSerial*, uint32_t, uint32_t);

bool makeActive(pid_t pid, CGWindowID window, bool withoutWindows) {
    static const auto setFront = lookUp<SetFront>("_SLPSSetFrontProcessWithOptions");
    static const auto serialFor = lookUp<SerialForPid>("GetProcessForPID");
    constexpr uint32_t kUserGenerated = 0x200, kWithoutWindows = 0x400;
    ProcessSerial serial;
    return setFront && serialFor && serialFor(pid, &serial) == noErr &&
           setFront(&serial, window, withoutWindows ? kWithoutWindows : kUserGenerated) == noErr;
}

/// Puts a window of one app in front while the keyboard stays with another.
void raiseQuietly(const zg::Address& target, id window, pid_t user) {
    // macOS only raises windows of the active app, so it is made active for a few hundredths of a second.
    const bool active = makeActive(target.pid, target.window, false);
    zg::axPerform(window, @"AXRaise");
    if (!active) return;
    for (int waited = 0; waited < 250; waited += 5) {
        NSArray* stack = CFBridgingRelease(
            CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
        NSUInteger first = [stack indexOfObjectPassingTest:^BOOL(NSDictionary* w, NSUInteger, BOOL*) { return [w[(id)kCGWindowLayer] intValue] == 0; }];
        if (first != NSNotFound && [stack[first][(id)kCGWindowNumber] unsignedIntValue] == target.window) break;
        pause(5);
    }
    zg::returnKeyboard(user);
}

/// The app's windows that are on screen, frontmost first.
NSArray<NSDictionary*>* windowsOf(pid_t pid) {
    NSArray* all = CFBridgingRelease(
        CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    return [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary* window, id) {
        return [window[(id)kCGWindowOwnerPID] intValue] == pid && [window[(id)kCGWindowAlpha] doubleValue] > 0.01;
    }]];
}

} // namespace

namespace zg {

NSRunningApplication* frontmostApp() {
    // App switches are only noticed on the main thread, so asking there gives the current answer.
    if (NSThread.isMainThread) return NSWorkspace.sharedWorkspace.frontmostApplication;
    __block NSRunningApplication* front;
    dispatch_sync(dispatch_get_main_queue(), ^{ front = NSWorkspace.sharedWorkspace.frontmostApplication; });
    return front;
}

bool bringToFront(pid_t pid) {
    // Asking through Accessibility works from a background app, which NSRunningApplication no longer does.
    return axSet(CFBridgingRelease(AXUIElementCreateApplication(pid)), @"AXFrontmost", @YES);
}

void returnKeyboard(pid_t pid) {
    const CGWindowID window = windowNumber(axValue(CFBridgingRelease(AXUIElementCreateApplication(pid)), @"AXFocusedWindow"));
    if (!makeActive(pid, window, true)) {
        bringToFront(pid);
        return;
    }
    // Without its windows, an app is not told by itself that it is active again.
    pause(20);
    tellFocus({pid, window, CGRectZero}, true);
}

CGWindowID windowNumber(id element) {
    static const auto getWindow = lookUp<GetWindow>("_AXUIElementGetWindow");
    CGWindowID number = 0;
    if (element && getWindow) getWindow((__bridge AXUIElementRef)element, &number);
    return number;
}

pid_t Target::pid() { return app().processIdentifier; }

NSRunningApplication* Target::app() {
    if (pid_) {
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid_];
        if (app && !app.terminated) return app;
        pid_ = 0;
        engaged_ = {};
    }
    return frontmostApp();
}

void Target::choose(pid_t pid) {
    if (pid == pid_) return;
    release();
    pid_ = pid;
}

bool Target::inFront() { return frontmostApp().processIdentifier == pid(); }

id Target::application() { return CFBridgingRelease(AXUIElementCreateApplication(pid())); }

id Target::window() {
    id app = application();
    if (id window = axValue(app, @"AXFocusedWindow")) return window;
    if (id window = axValue(app, @"AXMainWindow")) return window;
    return [axValue(app, @"AXWindows") firstObject];
}

Address Target::address() {
    const pid_t owner = pid();
    id current = window();
    if (const CGWindowID number = windowNumber(current)) return {owner, number, axFrame(current)};
    for (NSDictionary* window in windowsOf(owner))
        if ([window[(id)kCGWindowLayer] intValue] == 0) return {owner, [window[(id)kCGWindowNumber] unsignedIntValue], boundsOf(window)};
    return {owner, 0, CGRectZero};
}

Address Target::address(id element, CGPoint point) {
    const pid_t owner = pid();
    if (const CGWindowID number = windowNumber(element))
        for (NSDictionary* window in windowsOf(owner))
            if ([window[(id)kCGWindowNumber] unsignedIntValue] == number) return {owner, number, boundsOf(window)};
    for (NSDictionary* window in windowsOf(owner))
        if (CGRectContainsPoint(boundsOf(window), point)) return {owner, [window[(id)kCGWindowNumber] unsignedIntValue], boundsOf(window)};
    return address();
}

void Target::present() {
    NSRunningApplication* user = frontmostApp();
    const Address current = address();
    if (!current || user.processIdentifier == current.pid) return;
    id userWindow = axValue(CFBridgingRelease(AXUIElementCreateApplication(user.processIdentifier)), @"AXFocusedWindow");
    const CGRect userFrame = axFrame(userWindow);
    id window = this->window();
    if ([axValue(window, @"AXFullScreen") boolValue]) return;

    CGEventRef event = CGEventCreate(nullptr);
    const CGPoint pointer = CGEventGetLocation(event);
    CFRelease(event);
    const std::vector<Display> all = displays();
    const size_t theirs = displayAt(all, userWindow ? centre(userFrame) : pointer);
    const size_t ours = displayAt(all, centre(current.frame));
    const Rect frame = toRect(current.frame);
    Rect place = frame;
    if (stays_.count(current.window)) place = frame;
    else if (all.size() > 1 && ours == theirs) place = centredIn(frame, all[theirs ? 0 : 1].usable);
    else if (ours == theirs) place = besideUser(frame, toRect(userFrame), pointer.x, all[ours].usable);

    putBack();
    if (place.left != frame.left || place.top != frame.top || place.right != frame.right || place.bottom != frame.bottom) {
        CGPoint origin = CGPointMake(place.left, place.top);
        CGSize size = CGSizeMake(place.right - place.left, place.bottom - place.top);
        id position = CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &origin));
        id extent = CFBridgingRelease(AXValueCreate(kAXValueTypeCGSize, &size));
        // Apps limit a window's size to what fits where it is, and some apply changes late.
        for (int tries = 0; tries < 4; ++tries) {
            axSet(window, @"AXSize", extent);
            axSet(window, @"AXPosition", position);
            pause(30);
            const CGRect now = axFrame(window);
            if (CGPointEqualToPoint(now.origin, origin) && std::abs(now.size.width - size.width) < 2) break;
        }
        pause(200); // Pages take a moment to lay themselves out again.
    }
    // Only raise it if something is in the way: raising interrupts the user's app for an instant.
    std::vector<Rect> covers;
    if (windowsAbove(current.window, covers) && std::none_of(covers.begin(), covers.end(), [&](const Rect& c) {
            return std::min(c.right, place.right) - std::max(c.left, place.left) > 20 &&
                   std::min(c.bottom, place.bottom) - std::max(c.top, place.top) > 20;
        }))
        return;
    raiseQuietly(current, window, user.processIdentifier);
    engaged_ = {};
}

bool Target::engage() {
    if (inFront()) {
        engaged_ = {};
        moved_.reset(); // The user can see it now, so where it is has become their business.
        return true;
    }
    const Address current = address();
    if (!current) return false;
    if (Accessibility::pausesWhenCovered(current.pid) && !uncover(current)) return false;
    const bool active = [axValue(application(), @"AXFrontmost") boolValue];
    if (active && engaged_.window == current.window) return true;
    tellFocus(current, true);
    engaged_ = current;
    for (int waited = 0; waited < 100 && ![axValue(application(), @"AXFrontmost") boolValue]; waited += 5) pause(5);
    pause(15);
    return true;
}

bool Target::uncover(const Address& current) {
    const std::vector<Display> all = displays();
    const Display& display = all[displayAt(all, centre(current.frame))];
    const Rect area{display.whole.left, display.usable.top, display.whole.right, display.whole.bottom};

    std::vector<Rect> covers;
    const bool onScreen = windowsAbove(current.window, covers);
    if (!onScreen) return false;
    const CGRect f = current.frame;
    const Rect frame = toRect(f);
    const bool alreadyMoved = moved_ && CGPointEqualToPoint(moved_->to, f.origin);
    if (!isCovered(frame, covers, area)) return true;
    // Moved before, and nothing but a rounded corner shows: that is as good as it gets.
    const auto offset = zg::uncover(frame, covers, area);
    if (!offset) return false;
    if (std::hypot(offset->x, offset->y) < 1) return true;

    id window = this->window();
    CGPoint to = CGPointMake(f.origin.x + offset->x, f.origin.y + offset->y);
    if (!axSet(window, @"AXPosition", CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &to)))) return true;
    moved_ = Moved{window, alreadyMoved ? moved_->from : f.origin, axFrame(window).origin};
    pause(350); // Until the page is running again.
    return true;
}

void Target::putBack() {
    if (moved_ && CGPointEqualToPoint(axFrame(moved_->window).origin, moved_->to))
        axSet(moved_->window, @"AXPosition", CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &moved_->from)));
    moved_.reset();
}

void Target::release() {
    if (frontmostApp().processIdentifier != pid()) putBack();
    moved_.reset();
    if (engaged_ && frontmostApp().processIdentifier != engaged_.pid) tellFocus(engaged_, false);
    engaged_ = {};
}

} // namespace zg

#include "control/input.hpp"

#import <Carbon/Carbon.h>
#import <AppKit/AppKit.h>

#include <dlfcn.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <deque>
#include <map>
#include <mutex>
#include <sstream>
#include <thread>

#include "core/typing_pacer.hpp"

namespace zg {

using input::Route;

namespace {

/// A private source keeps keys the user is physically holding (such as the talk shortcut) out of our events.
CGEventSourceRef source() {
    static CGEventSourceRef shared = [] {
        CGEventSourceRef made = CGEventSourceCreate(kCGEventSourceStatePrivate);
        CGEventSourceSetUserData(made, kEventTag);
        // By default macOS ignores the real mouse and keyboard for a moment after every synthetic event.
        CGEventSourceSetLocalEventsSuppressionInterval(made, 0);
        return made;
    }();
    return shared;
}

void sleepFor(double seconds) { std::this_thread::sleep_for(std::chrono::duration<double>(seconds)); }

void post(CGEventRef event, pid_t pid) {
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, kEventTag);
    if (pid) CGEventPostToPid(pid, event);
    else CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
}

/// Addresses an event to one window. Apps look up its position in that window's own coordinates, which only this
/// private call can set.
void addressTo(CGEventRef event, const Address& to, CGPoint point) {
    static const auto setWindowLocation =
        reinterpret_cast<void (*)(CGEventRef, CGPoint)>(dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation"));
    CGEventSetLocation(event, point);
    if (setWindowLocation) setWindowLocation(event, CGPointMake(point.x - to.frame.origin.x, point.y - to.frame.origin.y));
}

void postMouse(const Address& to, Route route, CGEventType type, CGPoint point, CGMouseButton button, int clicks = 1) {
    if (route == Route::Pointer) {
        CGEventRef event = CGEventCreateMouseEvent(source(), type, point, button);
        CGEventSetIntegerValueField(event, kCGMouseEventClickState, clicks);
        CGEventSetFlags(event, static_cast<CGEventFlags>(0));
        post(event, 0);
        return;
    }
    static std::atomic<NSInteger> number = 0;
    const bool up = type == kCGEventLeftMouseUp || type == kCGEventRightMouseUp || type == kCGEventMouseMoved;
    // Cocoa fills in the window details that a bare Core Graphics event lacks.
    NSEvent* event = [NSEvent mouseEventWithType:static_cast<NSEventType>(type)
                                        location:NSMakePoint(point.x - to.frame.origin.x, CGRectGetMaxY(to.frame) - point.y)
                                   modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:to.window
                                         context:nil
                                     eventNumber:++number
                                      clickCount:clicks
                                        pressure:up ? 0 : 1];
    CGEventRef copy = CGEventCreateCopy(event.CGEvent);
    CGEventSetIntegerValueField(copy, kCGMouseEventButtonNumber, button);
    CGEventSetIntegerValueField(copy, kCGMouseEventWindowUnderMousePointer, to.window);
    CGEventSetIntegerValueField(copy, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, to.window);
    addressTo(copy, to, point);
    post(copy, to.pid);
}

void postKey(pid_t pid, CGKeyCode key, CGEventFlags flags) {
    for (bool down : {true, false}) {
        CGEventRef event = CGEventCreateKeyboardEvent(source(), key, down);
        CGEventSetFlags(event, flags);
        post(event, pid);
        sleepFor(0.008);
    }
}

/// Remembers where the user's pointer is and puts it back there.
class BorrowedPointer {
  public:
    explicit BorrowedPointer(Route route) : borrowed_(route == Route::Pointer) {
        CGEventRef current = CGEventCreate(nullptr);
        home_ = CGEventGetLocation(current);
        CFRelease(current);
    }
    ~BorrowedPointer() {
        if (!borrowed_) return;
        sleepFor(0.03);
        CGWarpMouseCursorPosition(home_);
        CGAssociateMouseAndMouseCursorPosition(true);
    }

  private:
    bool borrowed_;
    CGPoint home_;
};

const std::map<std::string, CGKeyCode> kNamedKeys = {
    {"enter", kVK_Return},      {"return", kVK_Return},     {"tab", kVK_Tab},           {"space", kVK_Space},
    {"escape", kVK_Escape},     {"esc", kVK_Escape},        {"delete", kVK_Delete},     {"backspace", kVK_Delete},
    {"forwarddelete", kVK_ForwardDelete}, {"up", kVK_UpArrow}, {"down", kVK_DownArrow}, {"left", kVK_LeftArrow},
    {"right", kVK_RightArrow},  {"home", kVK_Home},         {"end", kVK_End},           {"pageup", kVK_PageUp},
    {"pagedown", kVK_PageDown}, {"f1", kVK_F1},             {"f2", kVK_F2},             {"f3", kVK_F3},
    {"f4", kVK_F4},             {"f5", kVK_F5},             {"f6", kVK_F6},             {"f7", kVK_F7},
    {"f8", kVK_F8},             {"f9", kVK_F9},             {"f10", kVK_F10},           {"f11", kVK_F11},
    {"f12", kVK_F12}};

const std::map<std::string, CGEventFlags> kModifiers = {
    {"cmd", kCGEventFlagMaskCommand},    {"command", kCGEventFlagMaskCommand}, {"shift", kCGEventFlagMaskShift},
    {"opt", kCGEventFlagMaskAlternate},  {"option", kCGEventFlagMaskAlternate}, {"alt", kCGEventFlagMaskAlternate},
    {"ctrl", kCGEventFlagMaskControl},   {"control", kCGEventFlagMaskControl}, {"fn", kCGEventFlagMaskSecondaryFn}};

/// Finds the key that produces a character on the user's own keyboard layout.
bool keyFor(UniChar wanted, CGKeyCode& key, bool& shifted) {
    TISInputSourceRef layoutSource = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    auto* data = static_cast<CFDataRef>(TISGetInputSourceProperty(layoutSource, kTISPropertyUnicodeKeyLayoutData));
    bool found = false;
    if (data) {
        auto* layout = reinterpret_cast<const UCKeyboardLayout*>(CFDataGetBytePtr(data));
        for (int shift = 0; shift < 2 && !found; ++shift)
            for (CGKeyCode code = 0; code < 64 && !found; ++code) {
                UInt32 dead = 0;
                UniChar output[4];
                UniCharCount length = 0;
                UCKeyTranslate(layout, code, kUCKeyActionDown, shift ? shiftKey >> 8 : 0, LMGetKbdType(),
                               kUCKeyTranslateNoDeadKeysMask, &dead, 4, &length, output);
                if (length == 1 && output[0] == wanted) {
                    key = code;
                    shifted = shift;
                    found = true;
                }
            }
    }
    CFRelease(layoutSource);
    return found;
}

} // namespace

void input::click(const Address& to, CGPoint point, Button button, int count, Route route) {
    const bool left = button == Button::Left;
    const CGMouseButton which = left ? kCGMouseButtonLeft : kCGMouseButtonRight;
    BorrowedPointer pointer(route);
    postMouse(to, route, kCGEventMouseMoved, point, which, 0);
    sleepFor(0.03); // Let the app react to the pointer arriving.
    for (int i = 1; i <= count; ++i) {
        postMouse(to, route, left ? kCGEventLeftMouseDown : kCGEventRightMouseDown, point, which, i);
        sleepFor(0.02);
        postMouse(to, route, left ? kCGEventLeftMouseUp : kCGEventRightMouseUp, point, which, i);
        if (i < count) sleepFor(0.03);
    }
}

void input::drag(const Address& to, CGPoint from, CGPoint end, const std::function<void(CGPoint)>& onMove,
                 const Cancelled& cancelled, Route route) {
    BorrowedPointer pointer(route);
    postMouse(to, route, kCGEventMouseMoved, from, kCGMouseButtonLeft, 0);
    sleepFor(0.04);
    postMouse(to, route, kCGEventLeftMouseDown, from, kCGMouseButtonLeft);
    sleepFor(0.12); // Some apps only start a drag after a short hold.
    constexpr int kSteps = 45;
    CGPoint point = from;
    for (int i = 1; i <= kSteps && !cancelled(); ++i) {
        const double t = static_cast<double>(i) / kSteps, s = t * t * (3 - 2 * t);
        point = CGPointMake(from.x + (end.x - from.x) * s, from.y + (end.y - from.y) * s);
        postMouse(to, route, kCGEventLeftMouseDragged, point, kCGMouseButtonLeft);
        onMove(point);
        sleepFor(0.011);
    }
    sleepFor(0.08);
    postMouse(to, route, kCGEventLeftMouseUp, point, kCGMouseButtonLeft);
}

void input::scroll(const Address& to, CGPoint at, double dx, double dy, double seconds, const Cancelled& cancelled) {
    const int steps = std::max(1, static_cast<int>(seconds * 120));
    double sentX = 0, sentY = 0;
    for (int i = 1; i <= steps && !cancelled(); ++i) {
        const double t = static_cast<double>(i) / steps, s = 1 - std::pow(1 - t, 3);
        const double stepX = std::round(dx * s - sentX), stepY = std::round(dy * s - sentY);
        sentX += stepX;
        sentY += stepY;
        if (stepX != 0 || stepY != 0) {
            CGEventRef event = CGEventCreateScrollWheelEvent2(source(), kCGScrollEventUnitPixel, 2,
                                                              static_cast<int32_t>(-stepY), static_cast<int32_t>(-stepX), 0);
            CGEventSetIntegerValueField(event, kCGScrollWheelEventIsContinuous, 1);
            CGEventSetFlags(event, static_cast<CGEventFlags>(0));
            // The window an event belongs to, and the one under the pointer, under their undocumented numbers.
            for (int field : {51, 91, 92}) CGEventSetIntegerValueField(event, static_cast<CGEventField>(field), to.window);
            addressTo(event, to, at);
            post(event, to.pid);
        }
        sleepFor(1.0 / 120);
    }
    sleepFor(0.02);
}

std::string input::press(const Address& to, const std::string& shortcut) {
    std::string text = shortcut;
    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); });
    text.erase(std::remove(text.begin(), text.end(), ' '), text.end());
    if (text.empty()) return "No key was given.";

    CGEventFlags flags = 0;
    std::string key;
    if (text.ends_with("++") || text == "+") { // "cmd++" zooms in.
        key = "+";
        text.resize(text.size() - 1);
    }
    std::stringstream parts(text);
    for (std::string part; std::getline(parts, part, '+');) {
        if (part.empty()) continue;
        if (const auto modifier = kModifiers.find(part); modifier != kModifiers.end()) flags |= modifier->second;
        else if (key.empty()) key = part;
        else return "Only one key can be pressed at a time: " + shortcut;
    }
    if (key.empty()) return "The shortcut has no key besides modifiers: " + shortcut;

    if (const auto named = kNamedKeys.find(key); named != kNamedKeys.end()) {
        postKey(to.pid, named->second, flags);
        return {};
    }
    NSString* character = @(key.c_str());
    CGKeyCode code = 0;
    bool shifted = false;
    __block bool found = false;
    __block CGKeyCode foundCode = 0;
    __block bool foundShifted = false;
    if (character.length == 1) {
        // Keyboard layouts may only be read on the main thread.
        const UniChar wanted = [character characterAtIndex:0];
        auto lookup = ^{
            CGKeyCode c = 0;
            bool s = false;
            found = keyFor(wanted, c, s);
            foundCode = c;
            foundShifted = s;
        };
        if (NSThread.isMainThread) lookup();
        else dispatch_sync(dispatch_get_main_queue(), lookup);
        code = foundCode;
        shifted = foundShifted;
    }
    if (!found) return "Unknown key: " + key;
    postKey(to.pid, code, flags | (shifted ? kCGEventFlagMaskShift : static_cast<CGEventFlags>(0)));
    return {};
}

void input::typeCharacter(const Address& to, NSString* character) {
    std::vector<UniChar> units(character.length);
    [character getCharacters:units.data() range:NSMakeRange(0, character.length)];
    for (bool down : {true, false}) {
        CGEventRef event = CGEventCreateKeyboardEvent(source(), 0, down);
        CGEventKeyboardSetUnicodeString(event, units.size(), units.data());
        CGEventSetFlags(event, static_cast<CGEventFlags>(0));
        post(event, to.pid);
    }
}

struct Typist::Impl {
    std::mutex mutex;
    std::condition_variable wake, drained;
    std::deque<NSString*> pending;
    LineBreak lineBreak = LineBreak::Return;
    Address to;
    TypingPacer pacer;
    bool typing = false, quit = false;
    std::thread thread;

    void run() {
        pthread_setname_np("Typist");
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        auto due = std::chrono::steady_clock::now();
        std::unique_lock lock(mutex);
        while (true) {
            if (pending.empty()) {
                typing = false;
                drained.notify_all();
                wake.wait(lock, [&] { return quit || !pending.empty(); });
                if (quit) return;
                typing = true;
                due = std::chrono::steady_clock::now();
            }
            @autoreleasepool {
                NSString* character = pending.front();
                pending.pop_front();
                const double delay = pacer.next(pending.size());
                const LineBreak mode = lineBreak;
                const Address address = to;
                lock.unlock();
                if (![character isEqualToString:@"\n"]) input::typeCharacter(address, character);
                else if (mode == LineBreak::Space) input::typeCharacter(address, @" ");
                else input::press(address, mode == LineBreak::Return ? "enter" : "shift+enter");
                // Keeping a schedule, rather than sleeping a fixed time, absorbs the cost of posting events.
                due += std::chrono::duration_cast<std::chrono::steady_clock::duration>(std::chrono::duration<double>(delay));
                std::this_thread::sleep_until(due);
                lock.lock();
            }
        }
    }
};

Typist::Typist() : impl_(std::make_unique<Impl>()) {
    impl_->thread = std::thread([impl = impl_.get()] { impl->run(); });
}

Typist::~Typist() {
    {
        std::lock_guard lock(impl_->mutex);
        impl_->quit = true;
        impl_->pending.clear();
    }
    impl_->wake.notify_all();
    impl_->thread.join();
}

void Typist::begin(const Address& to, LineBreak lineBreak) {
    std::lock_guard lock(impl_->mutex);
    impl_->pending.clear();
    impl_->pacer.reset();
    impl_->lineBreak = lineBreak;
    impl_->to = to;
}

void Typist::add(NSString* text) {
    std::lock_guard lock(impl_->mutex);
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString* character, NSRange, NSRange, BOOL*) {
                              if ([character isEqualToString:@"\r\n"]) character = @"\n";
                              impl_->pending.push_back(character);
                          }];
    if (!impl_->pending.empty()) impl_->typing = true;
    impl_->wake.notify_all();
}

void Typist::finish(const Cancelled& cancelled) {
    std::unique_lock lock(impl_->mutex);
    while (impl_->typing || !impl_->pending.empty()) {
        impl_->drained.wait_for(lock, std::chrono::milliseconds(20));
        if (cancelled()) impl_->pending.clear();
    }
}

void Typist::cancel() {
    std::lock_guard lock(impl_->mutex);
    impl_->pending.clear();
}

} // namespace zg

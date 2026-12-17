#include "control/executor.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <thread>

#include "control/displays.hpp"
#include "core/scroll_settle.hpp"

namespace zg {
namespace {

using Clock = std::chrono::steady_clock;

void pause(int milliseconds) { std::this_thread::sleep_for(std::chrono::milliseconds(milliseconds)); }

/// Waits while `still` holds, for at most `limit`, checking every `interval` milliseconds. Goes by the clock rather
/// than by counting checks, because each check asks the app something and can itself take a while.
template <class Still> void waitWhile(std::chrono::milliseconds limit, int interval, Still still) {
    const auto deadline = Clock::now() + limit;
    while (Clock::now() < deadline && still()) pause(interval);
}

NSDictionary* failure(NSString* message) { return @{@"ok" : @NO, @"error" : message}; }
NSDictionary* failure(const std::string& message) { return failure(@(message.c_str())); }

NSString* text(const std::string& value) { return @(value.c_str()) ?: @""; }

bool isSingleLine(const std::string& role) {
    return role == "AXTextField" || role == "AXComboBox" || role == "AXSearchField";
}

/// Return sends the message in most web chats, so line breaks there need Shift. Document editors are different.
Typist::LineBreak lineBreakFor(id field, const std::string& url) {
    if (isSingleLine(toString(axValue(field, @"AXRole")))) return Typist::LineBreak::Space;
    const bool web = axValue(field, @"AXDOMClassList") != nil;
    const bool document = url.find("docs.google.com") != std::string::npos || url.find("notion.") != std::string::npos;
    return web && !document ? Typist::LineBreak::ShiftReturn : Typist::LineBreak::Return;
}

bool supports(id element, NSString* action) {
    CFArrayRef names = nullptr;
    AXUIElementCopyActionNames((__bridge AXUIElementRef)element, &names);
    return [CFBridgingRelease(names) containsObject:action];
}

} // namespace

Executor::Executor(CursorOverlay& cursor, const UserActivity& activity)
    : cursor_(cursor), activity_(activity),
      queue_(dispatch_queue_create("zero-gravity.control",
                                   dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0))),
      cancelled_([this] { return generation_ != current_; }) {}

void Executor::run(NSString* method, NSDictionary* parameters, Reply reply) {
    const uint64_t generation = generation_;
    dispatch_async(queue_, ^{
        @autoreleasepool {
            current_ = generation;
            NSDictionary* result = cancelled_() ? failure(@"Stopped by the user.") : perform(method, parameters);
            if (cancelled_()) result = failure(@"Stopped by the user.");
            reply(result);
        }
    });
}

void Executor::stop() {
    ++generation_;
    typist_.cancel();
    cursor_.setMood(CursorOverlay::Mood::Idle);
}

NSDictionary* Executor::perform(NSString* method, NSDictionary* p) {
    // The agent leaves the screen out when another of Claude's actions follows at once. Reading-only commands
    // exist to show it, so they always do.
    wantsScreen_ = ![p[@"screen"] isEqual:@NO] || [method isEqualToString:@"screen"] || [method isEqualToString:@"begin"];
    if ([method isEqualToString:@"begin"]) return begin();
    if ([method isEqualToString:@"release"]) {
        target_.release();
        if (borrowedFrom_ && target_.inFront() && activity_.secondsSinceLast() > 1) bringToFront(borrowedFrom_);
        borrowedFrom_ = 0;
        return @{@"ok" : @YES};
    }
    lastUsed_ = Clock::now();
    static NSSet* reading = [NSSet setWithArray:@[ @"screen", @"find", @"read_text", @"wait_for", @"screenshot" ]];
    if ([reading containsObject:method]) prepare();
    auto check = [&](const std::string& problem) { return problem.empty() ? screenAfter() : failure(problem); };

    if ([method isEqualToString:@"screen"]) return screenAfter();
    if ([method isEqualToString:@"show"]) {
        if (!presented_) present();
        return @{@"ok" : @YES};
    }
    if ([method isEqualToString:@"open_app"]) return openApp(p[@"name"]);
    if ([method isEqualToString:@"open_url"]) return openURL(p[@"url"]);
    if ([method isEqualToString:@"click"]) return click(p);
    if ([method isEqualToString:@"type_begin"]) return beginTyping(p);
    if ([method isEqualToString:@"type_add"]) {
        typist_.add(p[@"text"]);
        return @{@"ok" : @YES};
    }
    if ([method isEqualToString:@"type_end"]) return endTyping(p);
    if ([method isEqualToString:@"press"]) return press(p);
    if ([method isEqualToString:@"scroll"]) return scroll(p);
    if ([method isEqualToString:@"drag"]) return drag(p);
    if ([method isEqualToString:@"copy"]) return copy(p);
    if ([method isEqualToString:@"menu"]) {
        const pid_t before = frontmostApp().processIdentifier;
        prepare();
        const std::string problem = chooseMenu(target_.application(), p[@"path"], [&](CGPoint point) {
            // The menu bar on screen belongs to the app in front, so only point at it when that is ours.
            if (!target_.inFront()) return;
            cursor_.glideTo(point, cancelled_);
            cursor_.pulse();
        });
        keepInFront(before);
        return check(problem);
    }
    if ([method isEqualToString:@"window"]) return window(p[@"action"], p[@"display"]);
    if ([method isEqualToString:@"displays"]) {
        const Address mine = target_.chosen() ? target_.address() : Address{};
        return @{@"ok" : @YES, @"displays" : text(describeDisplays(currentDisplays(frontmostApp().processIdentifier, mine)))};
    }
    if ([method isEqualToString:@"wait_for"]) return waitFor(p);
    if ([method isEqualToString:@"find"]) {
        NSMutableArray* lines = [NSMutableArray array];
        Screen matches;
        matches.elements = accessibility_.find(toString(p[@"query"]));
        for (const Element& match : matches.elements) {
            Screen one;
            one.elements = {match};
            NSArray* parts = [text(one.describe()) componentsSeparatedByString:@"\n"];
            [lines addObject:parts[1]];
        }
        return @{@"ok" : @YES, @"matches" : [lines componentsJoinedByString:@"\n"]};
    }
    if ([method isEqualToString:@"frame"]) { // For tests: where an element is in the last screenshot.
        const CGRect frame = accessibility_.describe([p[@"id"] intValue]).frame;
        return @{@"ok" : @YES, @"point" : @[ @((CGRectGetMidX(frame) - screenshot_.origin.x) / screenshot_.scale),
                                             @((CGRectGetMidY(frame) - screenshot_.origin.y) / screenshot_.scale) ]};
    }
    if ([method isEqualToString:@"read_text"])
        return @{@"ok" : @YES, @"text" : text(accessibility_.text([p[@"id"] intValue]))};
    if ([method isEqualToString:@"clipboard"])
        return @{@"ok" : @YES, @"text" : [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @""};
    if ([method isEqualToString:@"screenshot"]) {
        uint32_t display = 0;
        if (NSNumber* number = p[@"display"]) {
            const std::vector<DisplayFacts> all = currentDisplays();
            const long index = number.longValue - 1;
            if (index < 0 || index >= static_cast<long>(all.size())) return failure([NSString stringWithFormat:@"There is no display %@.", number]);
            display = all[static_cast<size_t>(index)].id;
        }
        if (auto problem = takeScreenshot(target_.address(), [p[@"whole_screen"] boolValue], screenshot_, display); !problem.empty()) return failure(problem);
        return @{
            @"ok" : @YES, @"image" : [screenshot_.jpeg base64EncodedStringWithOptions:0],
            @"width" : @(screenshot_.width), @"height" : @(screenshot_.height)
        };
    }
    if ([method isEqualToString:@"apps"]) return @{@"ok" : @YES, @"apps" : installedApps()};
    return failure([@"Unknown command: " stringByAppendingString:method]);
}

NSDictionary* Executor::screenAfter(NSDictionary* extra) {
    pause(60); // One or two frames for the app to react.
    waitWhile(std::chrono::milliseconds(5000), 40, [&] { return !cancelled_() && accessibility_.loading(); });
    if (!wantsScreen_) return quietResult(extra);
    Screen screen = accessibility_.read();
    // A browser only starts describing its pages when first asked to, which takes a moment.
    const bool browser = isBrowser(text(screen.bundle)) && !screen.window.empty();
    for (int tries = 0; tries < 45 && !cancelled_() && browser && (screen.url.empty() || screen.loading); ++tries) {
        pause(80);
        screen = accessibility_.read();
    }
    for (int tries = 0; tries < 3 && !cancelled_() && screen.partial; ++tries) screen = accessibility_.read();
    NSMutableDictionary* result = [@{
        @"ok" : @YES, @"app" : text(screen.app), @"bundle" : text(screen.bundle), @"url" : text(screen.url),
        @"behind" : @(!target_.inFront()), @"screen" : text(screen.describe())
    } mutableCopy];
    [result addEntriesFromDictionary:extra];
    return result;
}

NSDictionary* Executor::quietResult(NSDictionary* extra) {
    NSRunningApplication* app = target_.app();
    // The safety checks need the page as well as the app: sending in a web chat is asked about, typing elsewhere not.
    const std::string url = accessibility_.url();
    NSMutableDictionary* result = [@{
        @"ok" : @YES, @"app" : app.localizedName ?: @"", @"bundle" : app.bundleIdentifier ?: @"", @"url" : text(url),
        @"behind" : @(!target_.inFront())
    } mutableCopy];
    [result addEntriesFromDictionary:extra];
    return result;
}

NSDictionary* Executor::begin() {
    // Carry on where the agent was working. After a while, or the first time, start with what the user looks at.
    if (!target_.chosen() || Clock::now() - lastUsed_ > std::chrono::seconds(60)) target_.choose(frontmostApp().processIdentifier);
    presented_ = false;
    return screenAfter(@{@"user_app" : frontmostApp().localizedName ?: @""});
}

void Executor::present() {
    for (int waited = 0; waited < 1500 && !cancelled_() && activity_.secondsSinceLast() < 0.2; waited += 20) pause(20);
    if (!cancelled_()) target_.present();
    presented_ = true;
}

void Executor::prepare() {
    if (!presented_) present();
    if (target_.engage()) return;
    for (int waited = 0; waited < 20000 && !cancelled_() && activity_.secondsSinceLast() < 1.5; waited += 100) pause(100);
    if (cancelled_()) return;
    if (!borrowedFrom_) borrowedFrom_ = frontmostApp().processIdentifier;
    bringToFront(target_.pid());
    pause(400);
    target_.engage();
}

void Executor::keepInFront(pid_t pid) {
    // A switch the user makes themselves comes with a click or a key press just before it.
    if (borrowedFrom_ || pid == target_.pid() || !target_.inFront() || activity_.secondsSinceLast() < 0.5) return;
    returnKeyboard(pid);
}

NSDictionary* Executor::openApp(NSString* name) {
    const pid_t before = frontmostApp().processIdentifier;
    pid_t pid = 0;
    if (auto problem = zg::openApp(name, pid); !problem.empty()) return failure(problem);
    target_.choose(pid);
    if (target_.window()) keepInFront(before);
    present();
    prepare();
    NSDictionary* result = screenAfter();
    return result;
}

NSDictionary* Executor::openURL(NSString* address) {
    const pid_t front = frontmostApp().processIdentifier;
    const std::string before = accessibility_.url();
    NSRunningApplication* browser = isBrowser(target_.app().bundleIdentifier) ? target_.app() : frontmostApp();
    pid_t pid = 0;
    if (auto problem = zg::openURL(address, browser, pid); !problem.empty()) return failure(problem);
    target_.choose(pid);
    keepInFront(front);
    present();
    prepare();
    // Wait for the new page to take over from whatever the browser was showing.
    const auto deadline = Clock::now() + std::chrono::seconds(8);
    while (Clock::now() < deadline && !cancelled_()) {
        keepInFront(front);
        const std::string url = accessibility_.url();
        if (!url.empty() && url != before && !accessibility_.loading()) break;
        if (url == before && !before.empty() && Clock::now() > deadline - std::chrono::seconds(6)) break;
        // The address may open in a new tab, which a remembered page would hide.
        if (url == before) accessibility_.forgetPage();
        pause(40);
    }
    return screenAfter();
}

NSDictionary* Executor::press(NSDictionary* p) {
    const bool system = [p[@"system"] boolValue];
    const pid_t before = frontmostApp().processIdentifier;
    if (!system) prepare();
    const Address to = system ? Address{} : target_.address();
    const int repeat = std::clamp([p[@"repeat"] intValue], 1, 100);
    for (int i = 0; i < repeat && !cancelled_(); ++i)
        if (auto problem = input::press(to, toString(p[@"keys"])); !problem.empty()) return failure(problem);
    NSDictionary* result = screenAfter();
    if (!system) keepInFront(before);
    return result;
}

id Executor::focusedElement() { return axValue(target_.application(), @"AXFocusedUIElement"); }

NSString* Executor::locate(NSDictionary* p, CGPoint& point, int* id) {
    if (const int number = [p[@"id"] intValue]) {
        ::id element = accessibility_.element(number);
        Element info = element ? accessibility_.describe(number) : Element{};
        if (info.role.empty()) return [NSString stringWithFormat:@"Element %d is no longer on screen. Look at the latest screen.", number];
        if (info.disabled) return [NSString stringWithFormat:@"\"%s\" is disabled right now.", info.label.c_str()];
        const CGRect window = axFrame(axValue(element, @"AXWindow"));
        auto hidden = [&] { return !CGRectIsEmpty(window) && !CGRectContainsPoint(window, CGPointMake(CGRectGetMidX(info.frame), CGRectGetMidY(info.frame))); };
        if (hidden() || info.frame.size.height < 1) {
            axPerform(element, @"AXScrollToVisible");
            CGRect previous = CGRectNull;
            for (int i = 0; i < 15; ++i) { // Until any scroll animation settles.
                pause(50);
                info = accessibility_.describe(number);
                if (CGRectEqualToRect(previous, info.frame)) break;
                previous = info.frame;
            }
        }
        if (info.frame.size.width < 1 || info.frame.size.height < 1) return @"That element has no visible area to click.";
        point = CGPointMake(CGRectGetMidX(info.frame), CGRectGetMidY(info.frame));
        if (id) *id = number;
        return nil;
    }
    if (!p[@"x"] || !p[@"y"]) return @"Say what to act on: an element id, or x and y from a screenshot.";
    if (!screenshot_.width) return @"Take a screenshot before using coordinates.";
    const double x = [p[@"x"] doubleValue], y = [p[@"y"] doubleValue];
    if (x < 0 || y < 0 || x > screenshot_.width || y > screenshot_.height) return @"Those coordinates are outside the screenshot.";
    point = CGPointMake(screenshot_.origin.x + x * screenshot_.scale, screenshot_.origin.y + y * screenshot_.scale);
    if (id) *id = 0;
    return nil;
}

NSString* Executor::pressAt(CGPoint point, int number, input::Button button, int count, input::Route route) {
    id element = number ? accessibility_.element(number) : nil;
    if (route == input::Route::Pointer) {
        // The real pointer reaches whatever is on top.
        bringToFront(target_.pid());
        pause(150);
        input::click({}, point, button, count, route);
        return nil;
    }
    if (element && button == input::Button::Left && count == 1) {
        const std::string role = toString(axValue(element, @"AXRole"));
        if (isSingleLine(role) || role == "AXTextArea") {
            axSet(element, @"AXFocused", @YES);
            pause(20);
            if ([axValue(element, @"AXFocused") isEqual:@YES]) return nil;
        } else if (role != "AXRow" && role != "AXCell" && role != "AXStaticText" && supports(element, @"AXPress")) {
            // Pressing through Accessibility cannot miss and leaves the user's pointer alone.
            AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)element, 0.3);
            if (axPerform(element, @"AXPress")) return nil;
        }
    }
    if (!element && screenshot_.wholeDisplay) {
        // In a picture of the whole display the spot can belong to any app, including the Dock and the menu bar.
        AXUIElementRef hit = nullptr;
        AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)CFBridgingRelease(AXUIElementCreateSystemWide()),
                                         static_cast<float>(point.x), static_cast<float>(point.y), &hit);
        id found = CFBridgingRelease(hit);
        pid_t owner = 0;
        if (found) AXUIElementGetPid((__bridge AXUIElementRef)found, &owner);
        NSRunningApplication* app = owner && owner != getpid() ? [NSRunningApplication runningApplicationWithProcessIdentifier:owner] : nil;
        if (app && app.activationPolicy != NSApplicationActivationPolicyRegular) {
            if (button == input::Button::Left && supports(found, @"AXPress") && axPerform(found, @"AXPress")) return nil;
            input::click({}, point, button, count, input::Route::Pointer);
            return nil;
        }
        if (app) target_.choose(owner);
        prepare();
    }
    const Address to = target_.address(element, point);
    if (!to) return @"There is no window to click in.";
    input::click(to, point, button, count);
    return nil;
}

NSDictionary* Executor::click(NSDictionary* p) {
    prepare(); // First, because it may move the window.
    CGPoint point;
    int number = 0;
    if (NSString* problem = locate(p, point, &number)) return failure(problem);
    cursor_.glideTo(point, cancelled_);
    if (CGPoint now; number && !locate(p, now, nullptr) && std::hypot(now.x - point.x, now.y - point.y) > 3) {
        point = now; // The page shifted in the meantime.
        cursor_.glideTo(point, cancelled_);
    }
    if (cancelled_()) return failure(@"Stopped.");
    cursor_.pulse();
    const pid_t front = frontmostApp().processIdentifier;
    const auto route = [p[@"use_real_pointer"] boolValue] ? input::Route::Pointer : input::Route::Direct;
    const auto button = [p[@"button"] isEqual:@"right"] ? input::Button::Right : input::Button::Left;
    const std::string before = accessibility_.url();
    const bool link = number && accessibility_.describe(number).role == "link";
    if (NSString* problem = pressAt(point, number, button, std::clamp([p[@"count"] intValue], 1, 3), route)) return failure(problem);
    if (link) // Give a navigation the chance to start, so the answer shows the new page.
        waitWhile(std::chrono::milliseconds(600), 30,
                  [&] { return !cancelled_() && !accessibility_.loading() && accessibility_.url() == before; });
    NSDictionary* result = screenAfter();
    if (route == input::Route::Direct) keepInFront(front);
    return result;
}

NSDictionary* Executor::beginTyping(NSDictionary* p) {
    prepare();
    const int number = [p[@"into"] intValue];
    if (number) {
        CGPoint point;
        if (NSString* problem = locate(@{@"id" : @(number)}, point, nullptr)) return failure(problem);
        cursor_.glideTo(point, cancelled_);
        if (cancelled_()) return failure(@"Stopped.");
        cursor_.pulse();
        if (NSString* problem = pressAt(point, number, input::Button::Left, 1, input::Route::Direct)) return failure(problem);
        pause(30);
    }
    id field = focusedElement();
    if (toString(axValue(field, @"AXSubrole")) == "AXSecureTextField")
        return failure(@"This is a password field. For safety the user has to type passwords themselves.");
    if (!number && field) {
        const CGRect frame = axFrame(field);
        const CGRect window = axFrame(axValue(field, @"AXWindow"));
        if (frame.size.height > 1 && CGRectIntersectsRect(frame, window)) {
            const CGRect visible = CGRectIntersection(frame, window);
            cursor_.glideTo(CGPointMake(CGRectGetMidX(visible), CGRectGetMidY(visible)), cancelled_);
        }
    }
    if ([p[@"replace"] boolValue]) {
        input::press(target_.address(), "cmd+a");
        pause(20);
        input::press(target_.address(), "delete");
        pause(20);
    }
    typist_.begin(target_.address(), lineBreakFor(field, accessibility_.url()));
    cursor_.setMood(CursorOverlay::Mood::Typing);
    return @{@"ok" : @YES};
}

NSDictionary* Executor::endTyping(NSDictionary* p) {
    typist_.finish(cancelled_);
    cursor_.setMood(CursorOverlay::Mood::Idle);
    if ([p[@"submit"] boolValue] && !cancelled_()) {
        pause(60);
        input::press(target_.address(), "enter");
        const std::string before = accessibility_.url();
        waitWhile(std::chrono::milliseconds(500), 30,
                  [&] { return !cancelled_() && !accessibility_.loading() && accessibility_.url() == before; });
    }
    return screenAfter();
}

NSDictionary* Executor::scroll(NSDictionary* p) {
    prepare();
    CGPoint point;
    const CGRect window = axFrame(target_.window());
    if ([p[@"id"] intValue]) {
        if (NSString* problem = locate(p, point, nullptr)) return failure(problem);
    } else {
        if (CGRectIsEmpty(window)) return failure(@"There is no window to scroll.");
        point = CGPointMake(CGRectGetMidX(window), CGRectGetMinY(window) + window.size.height * 0.55);
    }
    cursor_.glideTo(point, cancelled_);

    NSString* direction = p[@"direction"] ?: @"down";
    NSString* amount = p[@"amount"] ?: @"page";
    const double page = std::max(window.size.height * 0.75, 300.0);
    double distance = page, seconds = 0.35;
    if ([amount isEqual:@"little"]) distance = page * 0.35, seconds = 0.2;
    if ([amount isEqual:@"end"]) distance = 120000, seconds = 0.5;
    const double sign = [direction isEqual:@"up"] || [direction isEqual:@"left"] ? -1 : 1;
    const bool sideways = [direction isEqual:@"left"] || [direction isEqual:@"right"];
    const Address to = target_.address(accessibility_.element([p[@"id"] intValue]), point);
    // Watching a few values rather than reading the whole window, which used to cost most of a scroll. Apps
    // that will not say what is under a point still get the whole window compared, as before.
    const id area = accessibility_.scrollArea(point);
    const std::string first = accessibility_.scrollMark(point, area);
    const bool cheap = !first.empty();
    auto mark = [&] { return cheap ? accessibility_.scrollMark(point, area) : accessibility_.read().describe(); };
    ScrollSettle settle(cheap ? first : mark());
    input::scroll(to, point, sideways ? sign * distance : 0, sideways ? 0 : sign * distance, seconds, cancelled_);
    const auto deadline = Clock::now() + std::chrono::milliseconds(250);
    while (Clock::now() < deadline && !cancelled_()) {
        pause(30);
        if (settle.settled(mark())) break;
    }
    // The one full read, of where the content came to rest.
    return screenAfter();
}

NSDictionary* Executor::drag(NSDictionary* p) {
    CGPoint from, to;
    if (NSString* problem = locate(p[@"from"], from, nullptr)) return failure(problem);
    if (NSString* problem = locate(p[@"to"], to, nullptr)) return failure(problem);
    cursor_.glideTo(from, cancelled_);
    cursor_.pulse();
    const bool pointer = [p[@"use_real_pointer"] boolValue];
    if (pointer) {
        bringToFront(target_.pid());
        pause(150);
    } else {
        prepare();
    }
    const Address window = target_.address(accessibility_.element([p[@"from"][@"id"] intValue]), from);
    input::drag(window, from, to, [&](CGPoint point) { cursor_.follow(point); }, cancelled_,
                pointer ? input::Route::Pointer : input::Route::Direct);
    return screenAfter();
}

NSDictionary* Executor::copy(NSDictionary* p) {
    NSPasteboard* pasteboard = NSPasteboard.generalPasteboard;
    const int number = [p[@"id"] intValue];
    if (!number) {
        if (![p[@"text"] length]) return failure(@"Say what to copy: an element id, or the text itself.");
        [pasteboard clearContents];
        [pasteboard setString:p[@"text"] forType:NSPasteboardTypeString];
        return @{@"ok" : @YES, @"copied" : p[@"text"]};
    }
    id element = accessibility_.element(number);
    if (!element) return failure(@"That element is no longer on screen.");
    NSString* content = [text(accessibility_.text(number)) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!content.length) return failure(@"That element contains no text.");

    axPerform(element, @"AXScrollToVisible");
    pause(150);
    const CGRect frame = axFrame(element), window = axFrame(axValue(element, @"AXWindow"));
    const CGRect visible = CGRectIsEmpty(window) ? frame : CGRectIntersection(frame, window);
    if (!CGRectIsNull(visible) && visible.size.height > 1) {
        cursor_.glideTo(CGPointMake(CGRectGetMidX(visible), CGRectGetMidY(visible)), cancelled_);
        cursor_.pulse();
        cursor_.highlight(visible);
    }
    [pasteboard clearContents];
    [pasteboard setString:content forType:NSPasteboardTypeString];
    return @{@"ok" : @YES, @"copied" : content};
}

NSDictionary* Executor::window(NSString* action, NSNumber* display) {
    if ([action isEqualToString:@"bring_to_front"]) {
        bringToFront(target_.pid());
        pause(150);
        return screenAfter();
    }
    id window = target_.window();
    if (!window) return failure(@"This app has no window.");
    __block NSRect area;
    const CGRect frame = axFrame(window);
    if (display) {
        const std::vector<DisplayFacts> all = currentDisplays();
        const long index = display.longValue - 1;
        if (index < 0 || index >= static_cast<long>(all.size()))
            return failure([NSString stringWithFormat:@"There is no display %@. There %@ %zu.", display, all.size() == 1 ? @"is" : @"are", all.size()]);
        const Rect& usable = all[static_cast<size_t>(index)].usable;
        area = NSMakeRect(usable.left, usable.top, usable.right - usable.left, usable.bottom - usable.top);
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{
            NSScreen* screen = NSScreen.screens.firstObject;
            const CGFloat height = screen.frame.size.height;
            for (NSScreen* candidate in NSScreen.screens)
                if (NSPointInRect(NSMakePoint(CGRectGetMidX(frame), height - CGRectGetMidY(frame)), candidate.frame)) screen = candidate;
            const NSRect usable = screen.visibleFrame;
            area = NSMakeRect(usable.origin.x, height - NSMaxY(usable), usable.size.width, usable.size.height);
        });
    }
    // Where the user had it put is where it stays, rather than being moved out of their way later.
    target_.stay(windowNumber(window));
    auto place = [&](CGRect target) {
        id position = CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &target.origin));
        id size = CFBridgingRelease(AXValueCreate(kAXValueTypeCGSize, &target.size));
        // Size, position, size: macOS limits a window's size to what fits where it currently is.
        axSet(window, @"AXSize", size);
        axSet(window, @"AXPosition", position);
        return axSet(window, @"AXSize", size);
    };
    const CGFloat half = std::floor(area.size.width / 2), halfHeight = std::floor(area.size.height / 2);
    // Keeps its size if it fits.
    const CGSize kept = CGSizeMake(std::min(frame.size.width, area.size.width), std::min(frame.size.height, area.size.height));
    const CGRect centred = CGRectMake(std::floor(NSMidX(area) - kept.width / 2), std::floor(NSMidY(area) - kept.height / 2), kept.width, kept.height);
    bool done = false;
    if ([action isEqualToString:@"minimize"]) done = axSet(window, @"AXMinimized", @YES);
    else if ([action isEqualToString:@"fullscreen"]) {
        const bool full = [axValue(window, @"AXFullScreen") boolValue];
        if (display && !full) {
            place(centred); // A window goes full screen on the display it is on.
            pause(150);
        }
        done = axSet(window, @"AXFullScreen", @(!full));
    } else if ([action isEqualToString:@"maximize"]) done = place(area);
    else if ([action isEqualToString:@"center"]) done = place(centred);
    else if ([action isEqualToString:@"left"]) done = place(CGRectMake(area.origin.x, area.origin.y, half, area.size.height));
    else if ([action isEqualToString:@"right"]) done = place(CGRectMake(area.origin.x + half, area.origin.y, area.size.width - half, area.size.height));
    else if ([action isEqualToString:@"top"]) done = place(CGRectMake(area.origin.x, area.origin.y, area.size.width, halfHeight));
    else if ([action isEqualToString:@"bottom"])
        done = place(CGRectMake(area.origin.x, area.origin.y + halfHeight, area.size.width, area.size.height - halfHeight));
    else if ([action isEqualToString:@"close"]) done = axPerform(axValue(window, @"AXCloseButton"), @"AXPress");
    else return failure([@"Unknown window action: " stringByAppendingString:action]);
    return done ? screenAfter() : failure(@"This window does not allow that.");
}

NSDictionary* Executor::waitFor(NSDictionary* p) {
    const double seconds = std::clamp([p[@"seconds"] doubleValue], 0.1, 30.0);
    const std::string wanted = toString(p[@"text"]);
    const auto deadline = Clock::now() + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(seconds));
    while (Clock::now() < deadline && !cancelled_()) {
        if (!wanted.empty() && !accessibility_.find(wanted).empty()) return screenAfter();
        pause(wanted.empty() ? 20 : 120);
    }
    return wanted.empty() ? screenAfter() : failure("\"" + wanted + "\" did not appear.");
}

} // namespace zg

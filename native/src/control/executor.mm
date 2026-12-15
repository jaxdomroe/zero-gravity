#include "control/executor.hpp"

#include <algorithm>
#include <chrono>
#include <thread>

namespace zg {
namespace {

using Clock = std::chrono::steady_clock;

void pause(int milliseconds) { std::this_thread::sleep_for(std::chrono::milliseconds(milliseconds)); }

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

Executor::Executor(CursorOverlay& cursor)
    : cursor_(cursor),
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
    auto check = [&](const std::string& problem) { return problem.empty() ? screenAfter() : failure(problem); };

    if ([method isEqualToString:@"screen"]) return screenAfter();
    if ([method isEqualToString:@"open_app"]) return check(openApp(p[@"name"]));
    if ([method isEqualToString:@"open_url"]) return openURL(p[@"url"]);
    if ([method isEqualToString:@"click"]) return click(p);
    if ([method isEqualToString:@"type_begin"]) return beginTyping(p);
    if ([method isEqualToString:@"type_add"]) {
        typist_.add(p[@"text"]);
        return @{@"ok" : @YES};
    }
    if ([method isEqualToString:@"type_end"]) return endTyping(p);
    if ([method isEqualToString:@"press"]) {
        const int repeat = std::clamp([p[@"repeat"] intValue], 1, 100);
        for (int i = 0; i < repeat && !cancelled_(); ++i)
            if (auto problem = input::press(toString(p[@"keys"])); !problem.empty()) return failure(problem);
        return screenAfter();
    }
    if ([method isEqualToString:@"scroll"]) return scroll(p);
    if ([method isEqualToString:@"drag"]) return drag(p);
    if ([method isEqualToString:@"copy"]) return copy(p);
    if ([method isEqualToString:@"menu"])
        return check(chooseMenu(p[@"path"], [&](CGPoint point) {
            cursor_.glideTo(point, cancelled_);
            cursor_.pulse();
        }));
    if ([method isEqualToString:@"window"]) return window(p[@"action"]);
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
    if ([method isEqualToString:@"read_text"])
        return @{@"ok" : @YES, @"text" : text(accessibility_.text([p[@"id"] intValue]))};
    if ([method isEqualToString:@"clipboard"])
        return @{@"ok" : @YES, @"text" : [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @""};
    if ([method isEqualToString:@"screenshot"]) {
        if (auto problem = takeScreenshot(screenshot_); !problem.empty()) return failure(problem);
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
    for (int waited = 0; waited < 5000 && !cancelled_() && accessibility_.loading(); waited += 40) pause(40);
    Screen screen = accessibility_.read();
    // A browser only starts describing its pages when first asked to, which takes a moment.
    const bool browser = isBrowser(text(screen.bundle)) && !screen.window.empty();
    for (int tries = 0; tries < 45 && !cancelled_() && browser && (screen.url.empty() || screen.loading); ++tries) {
        pause(80);
        screen = accessibility_.read();
    }
    NSMutableDictionary* result = [@{
        @"ok" : @YES, @"app" : text(screen.app), @"bundle" : text(screen.bundle), @"url" : text(screen.url),
        @"screen" : text(screen.describe())
    } mutableCopy];
    [result addEntriesFromDictionary:extra];
    return result;
}

NSDictionary* Executor::openURL(NSString* address) {
    const std::string before = accessibility_.read().url;
    if (auto problem = zg::openURL(address); !problem.empty()) return failure(problem);
    // Wait for the new page to take over from whatever the browser was showing.
    const auto deadline = Clock::now() + std::chrono::seconds(8);
    while (Clock::now() < deadline && !cancelled_()) {
        const Screen screen = accessibility_.read();
        if (!screen.url.empty() && screen.url != before && !screen.loading) break;
        if (screen.url == before && !before.empty() && Clock::now() > deadline - std::chrono::seconds(6)) break;
        pause(40);
    }
    return screenAfter();
}

id Executor::focusedElement() const {
    id app = CFBridgingRelease(AXUIElementCreateApplication(frontmostApp().processIdentifier));
    return axValue(app, @"AXFocusedUIElement");
}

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

NSString* Executor::pressAt(CGPoint point, int number, input::Button button, int count) {
    id element = number ? accessibility_.element(number) : nil;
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
    // A real click lands on whatever is in front, so make sure that is the app we mean.
    id everything = CFBridgingRelease(AXUIElementCreateSystemWide());
    AXUIElementRef hit = nullptr;
    AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)everything, static_cast<float>(point.x),
                                     static_cast<float>(point.y), &hit);
    if (hit) {
        pid_t owner = 0, wanted = frontmostApp().processIdentifier;
        AXUIElementGetPid(hit, &owner);
        if (element) AXUIElementGetPid((__bridge AXUIElementRef)element, &wanted);
        CFRelease(hit);
        NSString* bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:owner].bundleIdentifier;
        const bool system = [@[ @"com.apple.dock", @"com.apple.systemuiserver", @"com.apple.controlcenter" ] containsObject:bundle ?: @""];
        if (element && owner != wanted && owner != getpid() && !system) return @"Another window is covering that spot.";
    }
    input::click(point, button, count);
    return nil;
}

NSDictionary* Executor::click(NSDictionary* p) {
    CGPoint point;
    int number = 0;
    if (NSString* problem = locate(p, point, &number)) return failure(problem);
    cursor_.glideTo(point, cancelled_);
    if (cancelled_()) return failure(@"Stopped.");
    cursor_.pulse();
    const auto button = [p[@"button"] isEqual:@"right"] ? input::Button::Right : input::Button::Left;
    const std::string before = accessibility_.read().url;
    const bool link = number && accessibility_.describe(number).role == "link";
    if (NSString* problem = pressAt(point, number, button, std::clamp([p[@"count"] intValue], 1, 3))) return failure(problem);
    if (link) // Give a navigation the chance to start, so the answer shows the new page.
        for (int waited = 0; waited < 600 && !cancelled_() && !accessibility_.loading() && accessibility_.read().url == before; waited += 60) pause(30);
    return screenAfter();
}

NSDictionary* Executor::beginTyping(NSDictionary* p) {
    const int number = [p[@"into"] intValue];
    if (number) {
        CGPoint point;
        if (NSString* problem = locate(@{@"id" : @(number)}, point, nullptr)) return failure(problem);
        cursor_.glideTo(point, cancelled_);
        if (cancelled_()) return failure(@"Stopped.");
        cursor_.pulse();
        if (NSString* problem = pressAt(point, number, input::Button::Left, 1)) return failure(problem);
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
        input::press("cmd+a");
        pause(20);
        input::press("delete");
        pause(20);
    }
    typist_.begin(lineBreakFor(field, accessibility_.read().url));
    cursor_.setMood(CursorOverlay::Mood::Typing);
    return @{@"ok" : @YES};
}

NSDictionary* Executor::endTyping(NSDictionary* p) {
    typist_.finish(cancelled_);
    cursor_.setMood(CursorOverlay::Mood::Idle);
    if ([p[@"submit"] boolValue] && !cancelled_()) {
        pause(60);
        input::press("enter");
        const std::string before = accessibility_.read().url;
        for (int waited = 0; waited < 500 && !cancelled_() && !accessibility_.loading() && accessibility_.read().url == before; waited += 60) pause(30);
    }
    return screenAfter();
}

NSDictionary* Executor::scroll(NSDictionary* p) {
    CGPoint point;
    const CGRect window = axFrame(axValue(CFBridgingRelease(AXUIElementCreateApplication(frontmostApp().processIdentifier)), @"AXFocusedWindow"));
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
    if ([amount isEqual:@"end"]) distance = 120000, seconds = 0.8;
    const double sign = [direction isEqual:@"up"] || [direction isEqual:@"left"] ? -1 : 1;
    const bool sideways = [direction isEqual:@"left"] || [direction isEqual:@"right"];
    input::scroll(point, sideways ? sign * distance : 0, sideways ? 0 : sign * distance, seconds, cancelled_);
    return screenAfter();
}

NSDictionary* Executor::drag(NSDictionary* p) {
    CGPoint from, to;
    if (NSString* problem = locate(p[@"from"], from, nullptr)) return failure(problem);
    if (NSString* problem = locate(p[@"to"], to, nullptr)) return failure(problem);
    cursor_.glideTo(from, cancelled_);
    cursor_.pulse();
    input::drag(from, to, [&](CGPoint point) { cursor_.follow(point); }, cancelled_);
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
    // Copying a real selection keeps links and formatting. The plain text is the fallback.
    const NSInteger before = pasteboard.changeCount;
    bool copied = false;
    if (accessibility_.select(number)) {
        pause(30);
        input::press("cmd+c");
        for (int waited = 0; waited < 400 && !copied; waited += 20) {
            pause(20);
            copied = pasteboard.changeCount != before && [pasteboard stringForType:NSPasteboardTypeString].length * 2 > content.length;
        }
    }
    if (!copied) {
        [pasteboard clearContents];
        [pasteboard setString:content forType:NSPasteboardTypeString];
    }
    return @{@"ok" : @YES, @"copied" : content};
}

NSDictionary* Executor::window(NSString* action) {
    id app = CFBridgingRelease(AXUIElementCreateApplication(frontmostApp().processIdentifier));
    id window = axValue(app, @"AXFocusedWindow");
    if (!window) return failure(@"There is no window in front.");
    __block NSRect area;
    const CGRect frame = axFrame(window);
    dispatch_sync(dispatch_get_main_queue(), ^{
        NSScreen* screen = NSScreen.screens.firstObject;
        const CGFloat height = screen.frame.size.height;
        for (NSScreen* candidate in NSScreen.screens)
            if (NSPointInRect(NSMakePoint(CGRectGetMidX(frame), height - CGRectGetMidY(frame)), candidate.frame)) screen = candidate;
        const NSRect usable = screen.visibleFrame;
        area = NSMakeRect(usable.origin.x, height - NSMaxY(usable), usable.size.width, usable.size.height);
    });
    auto place = [&](CGRect target) {
        id position = CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &target.origin));
        id size = CFBridgingRelease(AXValueCreate(kAXValueTypeCGSize, &target.size));
        // Size, position, size: macOS limits a window's size to what fits where it currently is.
        axSet(window, @"AXSize", size);
        axSet(window, @"AXPosition", position);
        return axSet(window, @"AXSize", size);
    };
    const CGFloat half = std::floor(area.size.width / 2);
    bool done = false;
    if ([action isEqualToString:@"minimize"]) done = axSet(window, @"AXMinimized", @YES);
    else if ([action isEqualToString:@"fullscreen"]) done = axSet(window, @"AXFullScreen", @(![axValue(window, @"AXFullScreen") boolValue]));
    else if ([action isEqualToString:@"maximize"]) done = place(area);
    else if ([action isEqualToString:@"left"]) done = place(CGRectMake(area.origin.x, area.origin.y, half, area.size.height));
    else if ([action isEqualToString:@"right"]) done = place(CGRectMake(area.origin.x + half, area.origin.y, half, area.size.height));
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

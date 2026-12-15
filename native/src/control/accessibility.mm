#include "control/accessibility.hpp"

#include <algorithm>
#include <chrono>
#include <map>
#include <mutex>
#include <thread>

namespace zg {
namespace {

using Clock = std::chrono::steady_clock;

// Limits that keep reading a huge window fast.
constexpr auto kReadBudget = std::chrono::milliseconds(350);
constexpr auto kFindBudget = std::chrono::milliseconds(1500);
constexpr size_t kMaxLines = 130;
constexpr size_t kMaxLabel = 90;

const std::map<std::string, std::string> kInteractive = {
    {"AXButton", "button"},         {"AXLink", "link"},           {"AXTextField", "field"},
    {"AXTextArea", "text area"},    {"AXComboBox", "combo box"},  {"AXSearchField", "search field"},
    {"AXCheckBox", "checkbox"},     {"AXRadioButton", "radio"},   {"AXPopUpButton", "dropdown"},
    {"AXMenuButton", "menu button"}, {"AXMenuItem", "menu item"}, {"AXSlider", "slider"},
    {"AXDisclosureTriangle", "disclosure"}, {"AXIncrementor", "stepper"}, {"AXColorWell", "color"},
    {"AXDockItem", "dock item"},    {"AXMenuBarItem", "menu"},    {"AXSwitch", "switch"}};

const std::map<std::string, std::string> kLandmarks = {
    {"AXLandmarkContentInfo", "footer"}, {"AXSectionFooter", "footer"},     {"AXLandmarkNavigation", "navigation"},
    {"AXLandmarkMain", "main content"},  {"AXLandmarkBanner", "header"},    {"AXLandmarkComplementary", "sidebar"},
    {"AXLandmarkSearch", "search area"}, {"AXDocumentArticle", "article"}};

NSArray<NSString*>* nodeAttributes() {
    static NSArray* names = @[
        @"AXRole", @"AXSubrole", @"AXTitle", @"AXDescription", @"AXValue", @"AXPosition", @"AXSize", @"AXChildren",
        @"AXEnabled", @"AXFocused", @"AXPlaceholderValue", @"AXHelp", @"AXSelected"
    ];
    return names;
}

/// Fetches everything about an element in one round trip to its app.
NSDictionary* fetch(id element) {
    CFArrayRef raw = nullptr;
    NSArray* names = nodeAttributes();
    if (AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)element, (__bridge CFArrayRef)names,
                                               static_cast<AXCopyMultipleAttributeOptions>(0), &raw) != kAXErrorSuccess)
        return nil;
    NSArray* values = CFBridgingRelease(raw);
    NSMutableDictionary* result = [NSMutableDictionary dictionaryWithCapacity:names.count];
    for (NSUInteger i = 0; i < values.count; ++i) {
        id value = values[i];
        if (value == NSNull.null) continue;
        if (CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID() &&
            AXValueGetType((__bridge AXValueRef)value) == kAXValueAXErrorType)
            continue;
        result[names[i]] = value;
    }
    return result;
}

CGRect frameOf(NSDictionary* attributes) {
    CGRect frame = CGRectZero;
    if (id position = attributes[@"AXPosition"])
        AXValueGetValue((__bridge AXValueRef)position, kAXValueTypeCGPoint, &frame.origin);
    if (id size = attributes[@"AXSize"]) AXValueGetValue((__bridge AXValueRef)size, kAXValueTypeCGSize, &frame.size);
    return frame;
}

std::string shorten(std::string text, size_t limit) {
    std::string out;
    bool space = false;
    for (unsigned char c : text) {
        if (c <= ' ') {
            space = !out.empty();
            continue;
        }
        if (space) out += ' ';
        space = false;
        if (out.size() >= limit && (c & 0xC0) != 0x80) return out + "…"; // Never cut a character in half.
        out += static_cast<char>(c);
    }
    return out;
}

std::string string(NSDictionary* attributes, NSString* name) { return toString(attributes[name]); }

/// The text an element contains, for controls that have no label of their own.
std::string innerText(NSArray* children, int depth) {
    std::string text;
    for (id child in children) {
        if (text.size() > kMaxLabel) break;
        NSDictionary* node = fetch(child);
        std::string part = string(node, @"AXRole") == "AXStaticText" ? string(node, @"AXValue") : "";
        if (part.empty()) part = string(node, @"AXTitle");
        if (part.empty()) part = string(node, @"AXDescription");
        if (part.empty() && depth > 0) part = innerText(node[@"AXChildren"], depth - 1);
        if (part.empty()) continue;
        if (!text.empty()) text += ' ';
        text += part;
    }
    return text;
}

/// False for text made only of icon-font glyphs, which mean nothing in words.
bool readable(const std::string& text) {
    for (size_t i = 0; i < text.size(); ++i) {
        const auto c = static_cast<unsigned char>(text[i]);
        if (c < 0x80) {
            if (c > ' ') return true;
        } else if (c >= 0xC0) {
            const auto next = i + 1 < text.size() ? static_cast<unsigned char>(text[i + 1]) : 0;
            const bool privateUse = c == 0xEE || (c == 0xEF && next < 0xA4) || c >= 0xF3;
            if (!privateUse) return true;
        }
    }
    return false;
}

bool isField(const std::string& role) {
    return role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox" || role == "AXSearchField";
}

std::string lower(std::string text) {
    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); });
    return text;
}

} // namespace

std::string toString(id value) {
    if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
    if ([value isKindOfClass:NSURL.class]) value = [value absoluteString];
    if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
    if (![value isKindOfClass:NSString.class]) return {};
    const char* text = [value UTF8String];
    return text ? text : "";
}

NSRunningApplication* frontmostApp() {
    // App switches are only noticed on the main thread, so asking there gives the current answer.
    if (NSThread.isMainThread) return NSWorkspace.sharedWorkspace.frontmostApplication;
    __block NSRunningApplication* front;
    dispatch_sync(dispatch_get_main_queue(), ^{ front = NSWorkspace.sharedWorkspace.frontmostApplication; });
    return front;
}

id axValue(id element, NSString* attribute) {
    if (!element) return nil;
    CFTypeRef value = nullptr;
    if (AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)attribute, &value) !=
        kAXErrorSuccess)
        return nil;
    return CFBridgingRelease(value);
}

CGRect axFrame(id element) { return element ? frameOf(fetch(element)) : CGRectZero; }

bool axPerform(id element, NSString* action) {
    const AXError error =
        AXUIElementPerformAction((__bridge AXUIElementRef)element, (__bridge CFStringRef)action);
    // Pressing a button that opens a menu only returns once the menu closes, so a timeout means it worked.
    return error == kAXErrorSuccess || error == kAXErrorCannotComplete;
}

bool axSet(id element, NSString* attribute, id value) {
    return AXUIElementSetAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)attribute,
                                        (__bridge CFTypeRef)value) == kAXErrorSuccess;
}

std::string Screen::describe() const {
    std::string out = "App: " + app;
    if (!window.empty()) out += "\nWindow: " + shorten(window, 120);
    if (!url.empty()) out += "\nURL: " + shorten(url, 200);
    if (loading) out += "\n(The page is still loading.)";
    auto line = [&](const Element& e) {
        out += "\n[" + std::to_string(e.id) + "] " + e.role;
        if (!e.label.empty()) out += " \"" + e.label + "\"";
        if (!e.value.empty()) out += " = \"" + e.value + "\"";
        if (e.focused) out += " (focused)";
        if (e.disabled) out += " (disabled)";
        if (e.offscreen) out += " (off screen)";
    };
    for (const Element& element : elements) line(element);
    if (omitted) out += "\n… " + std::to_string(omitted) + " more elements. Use find to search for one.";
    if (!landmarks.empty()) {
        out += "\nPage sections:";
        for (const Element& element : landmarks) line(element);
    }
    if (elements.size() < 4 && landmarks.empty())
        out += "\n(This app exposes little to Accessibility. Use screenshot to see it.)";
    return out;
}

Accessibility::Accessibility()
    : ids_([NSMapTable strongToStrongObjectsMapTable]), elements_([NSMutableDictionary dictionary]) {
    id everything = CFBridgingRelease(AXUIElementCreateSystemWide());
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)everything, 1.0); // Never hang on a frozen app.
}

bool Accessibility::enable(pid_t pid) {
    static std::mutex mutex;
    static NSMutableSet<NSNumber*>* enabled = [NSMutableSet set];
    {
        std::lock_guard lock(mutex);
        if ([enabled containsObject:@(pid)]) return true;
    }
    // A request made before the app has a window is silently lost.
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    if ([axValue(app, @"AXWindows") count] == 0) return false;
    {
        std::lock_guard lock(mutex);
        [enabled addObject:@(pid)];
    }
    NSString* bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL.path;
    NSString* frameworks = [bundle stringByAppendingPathComponent:@"Contents/Frameworks"];
    bool chromium = false;
    for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:frameworks error:nil])
        chromium |= [name hasPrefix:@"Electron Framework"] || [name hasSuffix:@" Framework.framework"];
    if (chromium) {
        axSet(app, @"AXManualAccessibility", @YES);
        axSet(app, @"AXEnhancedUserInterface", @YES);
    }
    return true;
}

void Accessibility::enableEverywhere() {
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    auto enableOnceReady = ^(pid_t pid) {
        dispatch_async(queue, ^{
            for (int tries = 0; tries < 40 && !enable(pid); ++tries) std::this_thread::sleep_for(std::chrono::milliseconds(250));
        });
    };
    for (NSRunningApplication* app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy != NSApplicationActivationPolicyRegular) continue;
        enableOnceReady(app.processIdentifier);
    }
    [NSWorkspace.sharedWorkspace.notificationCenter
        addObserverForName:NSWorkspaceDidLaunchApplicationNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification* note) {
                    enableOnceReady([note.userInfo[NSWorkspaceApplicationKey] processIdentifier]);
                }];
}

int Accessibility::identify(id element) {
    if (NSNumber* known = [ids_ objectForKey:element]) return known.intValue;
    if (elements_.count > 20000) { // A very long session: forget elements that are most likely gone.
        [ids_ removeAllObjects];
        [elements_ removeAllObjects];
    }
    const int number = nextId_++;
    [ids_ setObject:@(number) forKey:element];
    elements_[@(number)] = element;
    return number;
}

id Accessibility::element(int id) const { return elements_[@(id)]; }

id Accessibility::root(pid_t* pid) const {
    NSRunningApplication* front = frontmostApp();
    if (pid) *pid = front.processIdentifier;
    if (!front) return nil;
    enable(front.processIdentifier);
    id app = CFBridgingRelease(AXUIElementCreateApplication(front.processIdentifier));
    if (id window = axValue(app, @"AXFocusedWindow")) return window;
    if (id window = axValue(app, @"AXMainWindow")) return window;
    NSArray* windows = axValue(app, @"AXWindows");
    return windows.firstObject;
}

id Accessibility::webArea(id root) const {
    // Breadth first: the page is always close to the top.
    NSMutableArray* queue = root ? [NSMutableArray arrayWithObject:root] : [NSMutableArray array];
    for (NSUInteger i = 0; i < queue.count && i < 400; ++i) {
        if (toString(axValue(queue[i], @"AXRole")) == "AXWebArea") return queue[i];
        if (NSArray* children = axValue(queue[i], @"AXChildren")) [queue addObjectsFromArray:children];
    }
    return nil;
}

Element Accessibility::make(id element, NSDictionary* node) {
    const std::string role = string(node, @"AXRole"), subrole = string(node, @"AXSubrole");
    Element result;
    result.frame = frameOf(node);
    result.focused = [node[@"AXFocused"] isKindOfClass:NSNumber.class] && [node[@"AXFocused"] boolValue];
    result.disabled = node[@"AXEnabled"] && ![node[@"AXEnabled"] boolValue];

    if (const auto it = kInteractive.find(role); it != kInteractive.end()) {
        result.role = it->second;
        result.interactive = true;
    } else if (const auto mark = kLandmarks.find(subrole); mark != kLandmarks.end()) {
        result.role = mark->second;
    } else if (role == "AXStaticText") {
        result.role = "text";
    } else if (role == "AXHeading") {
        result.role = "heading";
    } else if (role == "AXImage") {
        result.role = "image";
    } else if (role == "AXRow" || role == "AXCell") {
        result.role = "row";
        result.interactive = true;
    } else {
        result.role = role.starts_with("AX") ? lower(role.substr(2)) : role;
    }
    if (subrole == "AXTabButton") result.role = "tab";
    if (subrole == "AXSecureTextField") result.role = "password field";
    if (subrole == "AXSwitch" || subrole == "AXToggle") result.role = "switch";

    result.label = string(node, @"AXTitle");
    if (result.label.empty()) result.label = string(node, @"AXDescription");
    if (isField(role)) {
        if (result.label.empty()) result.label = string(node, @"AXPlaceholderValue");
        if (subrole != "AXSecureTextField") result.value = shorten(string(node, @"AXValue"), 160);
    } else if (role == "AXCheckBox" || role == "AXRadioButton") {
        result.value = string(node, @"AXValue") == "1" ? "on" : "off";
    } else if (role == "AXPopUpButton" || role == "AXSlider" || role == "AXIncrementor") {
        result.value = shorten(string(node, @"AXValue"), kMaxLabel);
    } else if (role == "AXStaticText" && result.label.empty()) {
        result.label = string(node, @"AXValue");
    }
    if (result.label.empty() && (result.interactive || role == "AXHeading") && !isField(role))
        result.label = innerText(node[@"AXChildren"], 3);
    if (result.label.empty() && result.interactive) result.label = string(node, @"AXHelp");
    result.label = shorten(result.label, kMaxLabel);
    if (node[@"AXSelected"] && [node[@"AXSelected"] boolValue] && result.role != "text") result.value = "selected";
    result.id = identify(element);
    return result;
}

Element Accessibility::describe(int id) {
    ::id found = element(id);
    NSDictionary* node = found ? fetch(found) : nil;
    return node ? make(found, node) : Element{};
}

Screen Accessibility::read() {
    Screen screen;
    @autoreleasepool {
        pid_t pid = 0;
        ::id window = root(&pid);
        NSRunningApplication* front = frontmostApp();
        screen.app = toString(front.localizedName);
        screen.bundle = toString(front.bundleIdentifier);
        screen.window = toString(axValue(window, @"AXTitle"));

        const auto deadline = Clock::now() + kReadBudget;
        std::function<void(::id, CGRect, bool, int)> visit = [&](::id element, CGRect clip, bool inPage, int hiddenDepth) {
            if (Clock::now() > deadline || screen.elements.size() > 500) return;
            NSDictionary* node = fetch(element);
            if (!node) return;
            const std::string role = string(node, @"AXRole");
            const CGRect frame = frameOf(node);
            const bool sized = frame.size.width > 1 && frame.size.height > 1;
            const bool visible = !sized || CGRectIntersectsRect(frame, clip);

            if (role == "AXWebArea") {
                inPage = true;
                if (screen.url.empty()) screen.url = toString(axValue(element, @"AXURL"));
                ::id loaded = axValue(element, @"AXLoaded");
                if (loaded && ![loaded boolValue]) screen.loading = true;
            }
            if (inPage && kLandmarks.contains(string(node, @"AXSubrole")) && screen.landmarks.size() < 12) {
                Element landmark = make(element, node);
                landmark.offscreen = !sized || !visible; // Browsers report no size for what is scrolled away.
                screen.landmarks.push_back(std::move(landmark));
            }
            if (!visible) {
                // Keep looking for page sections a few levels down, but list nothing else.
                if (!inPage || hiddenDepth >= 4) return;
                for (::id child in node[@"AXChildren"]) visit(child, clip, inPage, hiddenDepth + 1);
                return;
            }

            const bool leaf = kInteractive.contains(role) && role != "AXMenuBarItem";
            const bool row = role == "AXRow";
            if (sized && (leaf || row || role == "AXStaticText" || role == "AXHeading" || role == "AXImage")) {
                Element item = make(element, node);
                const bool repeats = !screen.elements.empty() && !item.interactive &&
                                     screen.elements.back().label == item.label;
                const bool field = item.interactive && isField(role); // Fields matter even without a label.
                if (!repeats && (field || readable(item.label))) screen.elements.push_back(std::move(item));
                if (role == "AXHeading" || role == "AXImage" || role == "AXStaticText") {
                    // A heading's own text is already listed; a link inside it is not.
                    for (::id child in node[@"AXChildren"])
                        if (toString(axValue(child, @"AXRole")) == "AXLink") visit(child, clip, inPage, 0);
                    return;
                }
                if (leaf && role != "AXMenuItem") return;
            }
            const bool clips = role == "AXScrollArea" || role == "AXWebArea" || role == "AXWindow";
            const CGRect inner = sized && clips ? CGRectIntersection(frame, clip) : clip;
            NSArray* children = node[@"AXChildren"];
            if (role == "AXTable" || role == "AXOutline" || role == "AXList")
                if (NSArray* rows = axValue(element, @"AXVisibleRows") ?: axValue(element, @"AXVisibleChildren")) children = rows;
            for (::id child in children) visit(child, inner, inPage, 0);
        };

        ::id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
        // Open menus and pop-ups sit next to the window rather than inside it, and come first: they are on top.
        for (::id extra in axValue(app, @"AXChildren")) {
            const std::string role = toString(axValue(extra, @"AXRole"));
            const std::string subrole = toString(axValue(extra, @"AXSubrole"));
            const bool popup = role == "AXMenu" || (role == "AXWindow" && subrole != "AXStandardWindow" && ![extra isEqual:window]);
            if (popup && screen.elements.size() < 60) visit(extra, CGRectInfinite, false, 0);
        }
        for (::id item in axValue(axValue(app, @"AXMenuBar"), @"AXChildren"))
            if (toString(axValue(item, @"AXSelected")) == "1") visit(item, CGRectInfinite, false, 0);
        if (window) visit(window, axFrame(window), false, 0);

        // Too much to list: controls matter more than prose, and the top of the window more than the bottom.
        if (screen.elements.size() > kMaxLines) {
            size_t excess = screen.elements.size() - kMaxLines;
            screen.omitted = excess;
            for (size_t i = screen.elements.size(); i-- > 0 && excess;)
                if (!screen.elements[i].interactive) {
                    screen.elements.erase(screen.elements.begin() + static_cast<long>(i));
                    --excess;
                }
            screen.elements.resize(std::min(screen.elements.size(), kMaxLines));
        }
    }
    return screen;
}

std::vector<Element> Accessibility::find(const std::string& query) {
    std::vector<Element> matches;
    @autoreleasepool {
        std::vector<std::string> words;
        for (NSString* word in [@(lower(query).c_str()) componentsSeparatedByCharactersInSet:
                                                              NSCharacterSet.alphanumericCharacterSet.invertedSet])
            if (word.length) words.push_back(word.UTF8String);
        if (words.empty()) return matches;

        ::id window = root(nullptr);
        const CGRect clip = axFrame(window);
        const auto deadline = Clock::now() + kFindBudget;
        std::vector<std::pair<int, Element>> scored;
        NSMutableArray* queue = window ? [NSMutableArray arrayWithObject:window] : [NSMutableArray array];
        for (NSUInteger i = 0; i < queue.count && Clock::now() < deadline; ++i) {
            NSDictionary* node = fetch(queue[i]);
            if (NSArray* children = node[@"AXChildren"]) [queue addObjectsFromArray:children];
            const std::string text = lower(string(node, @"AXTitle") + " " + string(node, @"AXDescription") + " " +
                                           string(node, @"AXValue") + " " + string(node, @"AXPlaceholderValue"));
            const auto landmark = kLandmarks.find(string(node, @"AXSubrole"));
            const std::string kind = landmark == kLandmarks.end() ? "" : landmark->second;
            int hits = 0;
            for (const auto& word : words) hits += text.find(word) != std::string::npos || (!kind.empty() && kind.find(word) != std::string::npos);
            if (hits < static_cast<int>(words.size())) continue;
            Element item = make(queue[i], node);
            item.offscreen = !CGRectIntersectsRect(item.frame, clip);
            const int score = (kind.empty() ? 0 : 4) + (item.interactive ? 2 : 0) + (lower(item.label) == lower(query) ? 3 : 0);
            scored.emplace_back(score, std::move(item));
        }
        std::stable_sort(scored.begin(), scored.end(), [](auto& a, auto& b) { return a.first > b.first; });
        for (auto& [score, item] : scored)
            if (matches.size() < 25) matches.push_back(std::move(item));
    }
    return matches;
}

std::string Accessibility::text(int id) {
    @autoreleasepool {
        ::id window = root(nullptr);
        ::id page = webArea(window);
        ::id target = id ? element(id) : (page ?: window);
        if (!target) return {};

        // Browsers can hand over the exact text of any element.
        for (::id area = page; area;) {
            CFTypeRef range = nullptr, content = nullptr;
            AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)area, CFSTR("AXTextMarkerRangeForUIElement"),
                                                       (__bridge CFTypeRef)target, &range);
            if (!range) break;
            AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)area, CFSTR("AXStringForTextMarkerRange"),
                                                       range, &content);
            CFRelease(range);
            const std::string exact = toString(CFBridgingRelease(content));
            if (!exact.empty()) return exact;
            break;
        }

        // Otherwise collect it piece by piece, starting a new line wherever the text does.
        const auto deadline = Clock::now() + kFindBudget;
        std::string out;
        CGFloat line = -1e9;
        std::function<void(::id)> visit = [&](::id element) {
            if (Clock::now() > deadline || out.size() > 100000) return;
            NSDictionary* node = fetch(element);
            const std::string role = string(node, @"AXRole");
            if (string(node, @"AXSubrole") == "AXSecureTextField") return;
            if (role == "AXStaticText" || isField(role)) {
                const std::string value = string(node, @"AXValue");
                if (value.empty()) return;
                const CGRect frame = frameOf(node);
                if (!out.empty()) out += std::abs(CGRectGetMidY(frame) - line) > frame.size.height / 2 ? "\n" : " ";
                line = CGRectGetMidY(frame);
                out += value;
                return;
            }
            for (::id child in node[@"AXChildren"]) visit(child);
        };
        visit(target);
        return out;
    }
}

bool Accessibility::select(int id) {
    @autoreleasepool {
        ::id target = element(id);
        ::id page = webArea(root(nullptr));
        if (!target || !page) return false;
        CFTypeRef range = nullptr;
        AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)page, CFSTR("AXTextMarkerRangeForUIElement"),
                                                   (__bridge CFTypeRef)target, &range);
        return range && axSet(page, @"AXSelectedTextMarkerRange", CFBridgingRelease(range));
    }
}

bool Accessibility::loading() {
    @autoreleasepool {
        ::id loaded = axValue(webArea(root(nullptr)), @"AXLoaded");
        return loaded && ![loaded boolValue];
    }
}

} // namespace zg

#include "control/accessibility.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <map>
#include <mutex>
#include <thread>

#include "control/desktop.hpp"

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

/// What tells whether a remembered page is still the one in its window, and how far along it is.
NSArray<NSString*>* pageAttributes() {
    static NSArray* names = @[ @"AXRole", @"AXWindow", @"AXSize", @"AXURL", @"AXLoaded" ];
    return names;
}

/// Fetches everything about an element in one round trip to its app.
NSDictionary* fetch(id element, NSArray<NSString*>* names = nodeAttributes()) {
    CFArrayRef raw = nullptr;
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

/// The exact text of part of a web page, spaces included. Only browsers can do this.
std::string exactText(id page, id element) {
    CFTypeRef range = nullptr, content = nullptr;
    AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)page, CFSTR("AXTextMarkerRangeForUIElement"),
                                               (__bridge CFTypeRef)element, &range);
    if (!range) return {};
    AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)page, CFSTR("AXStringForTextMarkerRange"), range, &content);
    CFRelease(range);
    NSString* text = @(toString(CFBridgingRelease(content)).c_str());
    return toString([text stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""]); // Stands for a picture.
}

/// Text, links and styles flow within a line. Everything else on a page starts a new one.
bool isInline(NSDictionary* node) {
    const std::string role = string(node, @"AXRole");
    if (role == "AXStaticText" || role == "AXImage") return true;
    const bool style = string(node, @"AXSubrole").find("StyleGroup") != std::string::npos;
    if (role != "AXLink" && role != "AXButton" && !style) return false;
    for (id child in node[@"AXChildren"])
        if (!isInline(fetch(child))) return false;
    return true;
}

/// The text of part of a web page, with a line for each paragraph, heading and list item.
std::string pageText(id page, id target) {
    const auto deadline = Clock::now() + kFindBudget;
    std::string out;
    auto addLine = [&](const std::string& line) {
        NSString* text = [@(line.c_str()) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length) out += (out.empty() ? "" : "\n") + toString(text);
    };
    std::function<void(id, NSDictionary*)> visit = [&](id element, NSDictionary* node) {
        NSArray* children = node[@"AXChildren"];
        std::vector<NSDictionary*> nodes;
        bool flows = true;
        for (id child in children) {
            nodes.push_back(fetch(child) ?: @{});
            flows = flows && isInline(nodes.back());
        }
        if (flows) {
            addLine(exactText(page, element));
            return;
        }
        std::string line;
        for (NSUInteger i = 0; i < children.count && Clock::now() < deadline; ++i) {
            if (isInline(nodes[i])) {
                line += (line.empty() ? "" : " ") + exactText(page, children[i]);
                continue;
            }
            addLine(line);
            line.clear();
            visit(children[i], nodes[i]);
        }
        addLine(line);
    };
    visit(target, fetch(target));
    return Clock::now() < deadline ? out : exactText(page, target); // A very long page: all of it matters more than its lines.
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

/// Chrome, its relatives, and apps made with Electron.
bool isChromium(pid_t pid) {
    static std::mutex mutex;
    static std::map<pid_t, bool> known;
    std::lock_guard lock(mutex);
    if (const auto it = known.find(pid); it != known.end()) return it->second;
    NSString* bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL.path;
    NSString* frameworks = [bundle stringByAppendingPathComponent:@"Contents/Frameworks"];
    bool found = false;
    for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:frameworks error:nil])
        found |= [name hasPrefix:@"Electron Framework"] || [name hasSuffix:@" Framework.framework"];
    return known[pid] = found;
}

/// Only browsers and apps built on one have pages that load and have an address.
bool hasPages(pid_t pid) {
    return isChromium(pid) || isBrowser([NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier);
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
    if (partial) out += "\n(This app is slow to respond, so part of the window may be missing here.)";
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

Accessibility::Accessibility(Target& target)
    : target_(target), pageWindow_(nil), page_(nil), ids_([NSMapTable strongToStrongObjectsMapTable]), elements_([NSMutableDictionary dictionary]) {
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
    if (isChromium(pid)) {
        axSet(app, @"AXManualAccessibility", @YES);
        axSet(app, @"AXEnhancedUserInterface", @YES);
    }
    return true;
}

bool Accessibility::pausesWhenCovered(pid_t pid) {
    return isChromium(pid) || isBrowser([NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier);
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

id Accessibility::root() {
    enable(target_.pid());
    return target_.window();
}

id Accessibility::webArea(id window, NSDictionary* __strong* state) {
    if (!window) return nil;
    // Looking for the page takes hundreds of round trips, checking a remembered one takes one. A page counts as the
    // same while it is still a page, in this window and on screen: browsers drop the old one when they load a new
    // document, and a tab that is switched away from leaves the window.
    if (page_ && [pageWindow_ isEqual:window]) {
        NSDictionary* now = fetch(page_, pageAttributes());
        CGSize size = CGSizeZero;
        if (id extent = now[@"AXSize"]) AXValueGetValue((__bridge AXValueRef)extent, kAXValueTypeCGSize, &size);
        if (string(now, @"AXRole") == "AXWebArea" && [now[@"AXWindow"] isEqual:window] && size.width > 1 && size.height > 1) {
            if (state) *state = now;
            return page_;
        }
    }
    pageWindow_ = window;
    page_ = nil;
    // Breadth first: the page is always close to the top.
    NSMutableArray* queue = [NSMutableArray arrayWithObject:window];
    for (NSUInteger i = 0; i < queue.count && i < 400; ++i) {
        NSDictionary* node = fetch(queue[i]);
        if (string(node, @"AXRole") == "AXWebArea") {
            page_ = queue[i];
            break;
        }
        if (NSArray* children = node[@"AXChildren"]) [queue addObjectsFromArray:children];
    }
    if (state) *state = page_ ? fetch(page_, pageAttributes()) : nil;
    return page_;
}

NSDictionary* Accessibility::pageState() {
    if (!hasPages(target_.pid())) return nil;
    NSDictionary* state = nil;
    webArea(root(), &state);
    return state;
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
        ::id window = root();
        NSRunningApplication* running = target_.app();
        screen.app = toString(running.localizedName);
        screen.bundle = toString(running.bundleIdentifier);
        screen.window = toString(axValue(window, @"AXTitle"));

        const auto deadline = Clock::now() + kReadBudget;
        std::function<void(::id, CGRect, bool, int)> visit = [&](::id element, CGRect clip, bool inPage, int hiddenDepth) {
            if (Clock::now() > deadline) screen.partial = true;
            if (screen.partial || screen.elements.size() > 500) return;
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

        ::id app = target_.application();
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

        ::id window = root();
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
        ::id window = root();
        ::id page = webArea(window);
        ::id target = id ? element(id) : (page ?: window);
        if (!target) return {};

        if (page) {
            const std::string exact = pageText(page, target);
            if (!exact.empty()) return exact;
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

::id Accessibility::scrollArea(CGPoint point) {
    @autoreleasepool {
        AXUIElementRef raw = nullptr;
        const AXError error = AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)target_.application(),
                                                               static_cast<float>(point.x), static_cast<float>(point.y), &raw);
        ::id element = error == kAXErrorSuccess ? CFBridgingRelease(raw) : nil;
        // Scroll areas carry scroll bars. A browser's page often has none, but it is what moves.
        for (int depth = 0; depth < 30 && element; ++depth) {
            const std::string role = toString(axValue(element, @"AXRole"));
            if (role == "AXScrollArea" || role == "AXWebArea") return element;
            if (role == "AXWindow") return nil;
            element = axValue(element, @"AXParent");
        }
        return nil;
    }
}

std::string Accessibility::scrollMark(CGPoint point, ::id area) {
    @autoreleasepool {
        std::string mark;
        auto add = [&](::id value) {
            if (!value) return;
            CGPoint position;
            if (CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID() &&
                AXValueGetValue((__bridge AXValueRef)value, kAXValueTypeCGPoint, &position))
                mark += std::to_string(std::lround(position.x)) + "," + std::to_string(std::lround(position.y));
            else
                mark += toString(value);
            mark += ';';
        };
        // What is under the point is replaced, or moves, when its content scrolls.
        AXUIElementRef raw = nullptr;
        if (AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)target_.application(), static_cast<float>(point.x),
                                             static_cast<float>(point.y), &raw) == kAXErrorSuccess) {
            ::id hit = CFBridgingRelease(raw);
            mark += std::to_string(CFHash((__bridge CFTypeRef)hit)) + '@';
            add(axValue(hit, @"AXPosition"));
        }
        if (area) {
            add(axValue(axValue(area, @"AXVerticalScrollBar"), @"AXValue"));
            add(axValue(axValue(area, @"AXHorizontalScrollBar"), @"AXValue"));
            // Pages: the first thing on them moves with the content, unless it is pinned in place.
            add(axValue([axValue(area, @"AXChildren") firstObject], @"AXPosition"));
        }
        return mark;
    }
}

bool Accessibility::loading() {
    @autoreleasepool {
        ::id loaded = pageState()[@"AXLoaded"];
        return loaded && ![loaded boolValue];
    }
}

std::string Accessibility::url() {
    @autoreleasepool {
        return toString(pageState()[@"AXURL"]);
    }
}

} // namespace zg

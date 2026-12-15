#include "control/desktop.hpp"

#import <ScreenCaptureKit/ScreenCaptureKit.h>

#include <thread>

#include "control/accessibility.hpp"

namespace zg {
namespace {

constexpr double kScreenshotWidth = 1280;

void pause(int milliseconds) { std::this_thread::sleep_for(std::chrono::milliseconds(milliseconds)); }

/// "VS Code" -> "vscode", so spacing and punctuation never matter.
NSString* squash(NSString* text) {
    NSString* plain = [text stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
    return [[plain componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]
        componentsJoinedByString:@""];
}

NSDictionary<NSString*, NSURL*>* scanApps() {
    NSMutableDictionary<NSString*, NSURL*>* apps = [NSMutableDictionary dictionary];
    NSArray* folders = @[
        @"/System/Applications", @"/System/Applications/Utilities", @"/System/Library/CoreServices/Applications",
        @"/Applications/Utilities", @"/Applications", [@"~/Applications" stringByExpandingTildeInPath]
    ];
    NSFileManager* files = NSFileManager.defaultManager;
    for (NSString* folder in folders)
        for (NSString* entry in [files contentsOfDirectoryAtPath:folder error:nil]) {
            NSString* path = [folder stringByAppendingPathComponent:entry];
            if ([entry.pathExtension isEqualToString:@"app"]) {
                apps[entry.stringByDeletingPathExtension] = [NSURL fileURLWithPath:path];
            } else if ([folder hasSuffix:@"Applications"] && ![folder hasPrefix:@"/System"]) {
                // Suites such as Adobe's keep their apps one folder down.
                for (NSString* inner in [files contentsOfDirectoryAtPath:path error:nil])
                    if ([inner.pathExtension isEqualToString:@"app"] && !apps[inner.stringByDeletingPathExtension])
                        apps[inner.stringByDeletingPathExtension] =
                            [NSURL fileURLWithPath:[path stringByAppendingPathComponent:inner]];
            }
        }
    apps[@"Finder"] = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Finder.app"];
    // Safari lives on a sealed volume and is missing from some directory listings.
    if (!apps[@"Safari"])
        if (NSURL* safari = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.Safari"])
            apps[@"Safari"] = safari;
    return apps;
}

NSString* alias(NSString* squashed) {
    static NSDictionary* aliases = @{
        @"chrome" : @"googlechrome", @"vscode" : @"visualstudiocode", @"code" : @"visualstudiocode",
        @"word" : @"microsoftword", @"excel" : @"microsoftexcel", @"powerpoint" : @"microsoftpowerpoint",
        @"outlook" : @"microsoftoutlook", @"teams" : @"microsoftteams", @"edge" : @"microsoftedge",
        @"settings" : @"systemsettings", @"preferences" : @"systemsettings", @"systempreferences" : @"systemsettings",
        @"imessage" : @"messages", @"photoshop" : @"adobephotoshop", @"facetime" : @"facetime",
        @"resolve" : @"davinciresolve", @"zoom" : @"zoomus", @"files" : @"finder"
    };
    return aliases[squashed] ?: squashed;
}

bool waitUntil(int milliseconds, bool (^ready)(void)) {
    for (int waited = 0; waited < milliseconds; waited += 25) {
        if (ready()) return true;
        pause(25);
    }
    return ready();
}

std::string openAndWait(void (^start)(void (^done)(NSRunningApplication*, NSError*)), NSRunningApplication* __strong* opened) {
    __block NSRunningApplication* app;
    __block NSError* problem;
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    start(^(NSRunningApplication* running, NSError* error) {
        app = running;
        problem = error;
        dispatch_semaphore_signal(finished);
    });
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC))) return "The app took too long to open.";
    if (problem) return toString(problem.localizedDescription);
    *opened = app;
    return {};
}

} // namespace

NSArray<NSString*>* installedApps() {
    return [scanApps().allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

NSURL* findApp(NSString* name) {
    NSString* wanted = squash(name);
    if ([wanted hasSuffix:@"app"] && wanted.length > 3) wanted = [wanted substringToIndex:wanted.length - 3];
    wanted = alias(wanted);
    if (!wanted.length) return nil;
    NSDictionary<NSString*, NSURL*>* apps = scanApps();
    NSString* best = nil;
    for (NSString* app in apps) {
        NSString* candidate = squash(app);
        if ([candidate isEqualToString:wanted]) return apps[app];
        // "photoshop 2026" for "Adobe Photoshop 2026". The shortest match is the closest one.
        if (wanted.length >= 4 && [candidate containsString:wanted] && (!best || app.length < best.length)) best = app;
    }
    return best ? apps[best] : nil;
}

bool isBrowser(NSString* bundle) {
    static NSSet* browsers = [NSSet setWithArray:@[
        @"com.apple.Safari", @"com.google.Chrome", @"com.google.Chrome.beta", @"com.google.Chrome.canary",
        @"com.google.Chrome.for.testing", @"org.mozilla.firefox", @"com.microsoft.edgemac", @"com.brave.Browser",
        @"company.thebrowser.Browser", @"company.thebrowser.dia", @"com.operasoftware.Opera", @"com.vivaldi.Vivaldi",
        @"org.chromium.Chromium", @"app.zen-browser.zen", @"com.duckduckgo.macos.browser", @"com.kagi.kagimacOS"
    ]];
    return bundle && [browsers containsObject:bundle];
}

std::string openApp(NSString* name) {
    NSURL* url = findApp(name);
    if (!url) return "No installed app is called \"" + toString(name) + "\".";
    NSRunningApplication* app;
    const std::string problem = openAndWait(
        ^(void (^done)(NSRunningApplication*, NSError*)) {
            [NSWorkspace.sharedWorkspace openApplicationAtURL:url
                                                configuration:[NSWorkspaceOpenConfiguration configuration]
                                            completionHandler:done];
        },
        &app);
    if (!problem.empty()) return problem;
    const pid_t pid = app.processIdentifier;
    if (!waitUntil(6000, ^bool { return frontmostApp().processIdentifier == pid; })) return "The app opened but did not come to the front.";
    Accessibility::enable(pid);
    id element = CFBridgingRelease(AXUIElementCreateApplication(pid));
    waitUntil(4000, ^bool { return axValue(element, @"AXFocusedWindow") != nil || [axValue(element, @"AXWindows") count] > 0; });
    return {};
}

std::string openURL(NSString* address) {
    address = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![address containsString:@"://"]) address = [@"https://" stringByAppendingString:address];
    NSURL* url = [NSURL URLWithString:address];
    if (!url.host.length || !([url.scheme isEqualToString:@"https"] || [url.scheme isEqualToString:@"http"]))
        return "That is not a web address: " + toString(address);

    NSRunningApplication* front = frontmostApp();
    NSURL* browser = isBrowser(front.bundleIdentifier)
                         ? front.bundleURL
                         : [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"https://example.com"]];
    if (!browser) return "No web browser was found.";
    NSRunningApplication* app;
    const std::string problem = openAndWait(
        ^(void (^done)(NSRunningApplication*, NSError*)) {
            [NSWorkspace.sharedWorkspace openURLs:@[ url ]
                             withApplicationAtURL:browser
                                    configuration:[NSWorkspaceOpenConfiguration configuration]
                                completionHandler:done];
        },
        &app);
    if (!problem.empty()) return problem;
    const pid_t pid = app.processIdentifier;
    waitUntil(6000, ^bool { return frontmostApp().processIdentifier == pid; });
    Accessibility::enable(pid);
    return {};
}

std::string takeScreenshot(Screenshot& result) {
    if (!CGPreflightScreenCaptureAccess()) return "Screen Recording permission has not been granted to Zero Gravity.";
    id app = CFBridgingRelease(AXUIElementCreateApplication(frontmostApp().processIdentifier));
    const CGRect window = axFrame(axValue(app, @"AXFocusedWindow"));
    CGDirectDisplayID display = CGMainDisplayID();
    uint32_t count = 0;
    CGGetDisplaysWithPoint(CGPointMake(CGRectGetMidX(window), CGRectGetMidY(window)), 1, &display, &count);
    if (!count) display = CGMainDisplayID();
    const CGRect bounds = CGDisplayBounds(display);
    const double scale = std::max(bounds.size.width / kScreenshotWidth, 1.0);

    __block CGImageRef image = nullptr;
    __block NSError* problem;
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent* content, NSError* error) {
        SCDisplay* target = nil;
        for (SCDisplay* candidate in content.displays)
            if (candidate.displayID == display) target = candidate;
        if (!target) {
            problem = error;
            dispatch_semaphore_signal(finished);
            return;
        }
        NSMutableArray* own = [NSMutableArray array];
        for (SCRunningApplication* candidate in content.applications)
            if (candidate.processID == getpid()) [own addObject:candidate];
        SCContentFilter* filter = [[SCContentFilter alloc] initWithDisplay:target excludingApplications:own exceptingWindows:@[]];
        SCStreamConfiguration* configuration = [SCStreamConfiguration new];
        configuration.width = static_cast<size_t>(bounds.size.width / scale);
        configuration.height = static_cast<size_t>(bounds.size.height / scale);
        configuration.showsCursor = NO;
        [SCScreenshotManager captureImageWithFilter:filter
                                      configuration:configuration
                                  completionHandler:^(CGImageRef captured, NSError* captureError) {
                                      image = captured ? CGImageRetain(captured) : nullptr;
                                      problem = captureError;
                                      dispatch_semaphore_signal(finished);
                                  }];
    }];
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) || !image)
        return problem ? toString(problem.localizedDescription) : "The screen could not be captured.";
    NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
    result.width = static_cast<int>(CGImageGetWidth(image));
    result.height = static_cast<int>(CGImageGetHeight(image));
    CGImageRelease(image);
    result.jpeg = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor : @0.72}];
    result.origin = bounds.origin;
    result.scale = bounds.size.width / result.width;
    return {};
}

std::string chooseMenu(NSString* path, const std::function<void(CGPoint)>& onMenu) {
    NSMutableArray<NSString*>* steps = [NSMutableArray array];
    for (NSString* part in [path componentsSeparatedByString:@">"]) {
        NSString* title = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (title.length) [steps addObject:title];
    }
    if (steps.count < 2) return "Give the full path, for example \"File > Save\".";

    id app = CFBridgingRelease(AXUIElementCreateApplication(frontmostApp().processIdentifier));
    id level = axValue(app, @"AXMenuBar");
    for (NSUInteger depth = 0; depth < steps.count; ++depth) {
        NSString* wanted = squash(steps[depth]);
        id exact = nil, close = nil;
        NSMutableArray<NSString*>* titles = [NSMutableArray array];
        for (id item in axValue(level, @"AXChildren")) {
            NSString* title = @(toString(axValue(item, @"AXTitle")).c_str());
            if (!title.length) continue;
            [titles addObject:title];
            if ([squash(title) isEqualToString:wanted]) exact = exact ?: item;
            else if ([squash(title) hasPrefix:wanted]) close = close ?: item;
        }
        id item = exact ?: close;
        if (!item)
            return "There is no menu item \"" + toString(steps[depth]) + "\". Available: " +
                   toString([titles componentsJoinedByString:@", "]);
        if (depth == 0) {
            const CGRect frame = axFrame(item);
            onMenu(CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)));
        }
        if (depth + 1 == steps.count) {
            if ([axValue(item, @"AXEnabled") isEqual:@NO]) return "\"" + toString(path) + "\" is greyed out right now.";
            return axPerform(item, @"AXPress") ? "" : "The menu item did not respond.";
        }
        level = [axValue(item, @"AXChildren") firstObject];
        if (!level) return "\"" + toString(steps[depth]) + "\" has no submenu.";
    }
    return {};
}

} // namespace zg

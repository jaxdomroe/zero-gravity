// Stands in for whatever the user is working in while the agent works behind it: a full-screen window with a text
// view. It reports everything that reaches it, and can act as the user's hands on the real keyboard.

#import <AppKit/AppKit.h>

#include <cstdio>
#include <string>

static int losses, clicks;
static NSTextView* text;

static void report() {
    CGEventRef event = CGEventCreate(nullptr);
    const CGPoint pointer = CGEventGetLocation(event);
    CFRelease(event);
    NSDictionary* state = @{
        @"active" : @(NSApp.active && text.window.keyWindow), @"text" : text.string, @"losses" : @(losses), @"clicks" : @(clicks),
        @"pointer" : @[ @(round(pointer.x)), @(round(pointer.y)) ]
    };
    NSData* json = [NSJSONSerialization dataWithJSONObject:state options:0 error:nil];
    std::printf("%.*s\n", static_cast<int>(json.length), static_cast<const char*>(json.bytes));
    std::fflush(stdout);
}

static void typeOnRealKeyboard(NSString* line) {
    for (NSUInteger i = 0; i < line.length; ++i) {
        const UniChar unit = [line characterAtIndex:i];
        for (bool down : {true, false}) {
            CGEventRef event = CGEventCreateKeyboardEvent(nullptr, 0, down);
            CGEventKeyboardSetUnicodeString(event, 1, &unit);
            CGEventSetFlags(event, static_cast<CGEventFlags>(0));
            CGEventPost(kCGHIDEventTap, event);
            CFRelease(event);
        }
        usleep(15000);
    }
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSRect frame = NSScreen.mainScreen.visibleFrame;
        if (getenv("COVER_DOCK")) frame = NSMakeRect(0, 0, frame.size.width, NSMaxY(frame));
        frame = [NSWindow contentRectForFrameRect:frame styleMask:NSWindowStyleMaskTitled];
        NSWindow* window = [[NSWindow alloc] initWithContentRect:frame
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.title = @"Zero Gravity test: please do not touch anything for half a minute";
        text = [[NSTextView alloc] initWithFrame:window.contentView.bounds];
        text.font = [NSFont systemFontOfSize:28];
        text.automaticTextReplacementEnabled = text.automaticSpellingCorrectionEnabled = NO;
        window.contentView = text;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:text];
        [NSApp activateIgnoringOtherApps:YES];
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                              handler:^(NSEvent* event) {
                                                  clicks += NSPointInRect(event.locationInWindow, text.bounds);
                                                  return event;
                                              }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(NSNotification*) { ++losses; }];
            std::puts("ready");
            std::fflush(stdout);
        });
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            char line[4096];
            while (std::fgets(line, sizeof line, stdin)) {
                NSString* command = [@(line) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
                if ([command hasPrefix:@"type "])
                    dispatch_async(dispatch_get_global_queue(0, 0), ^{ typeOnRealKeyboard([command substringFromIndex:5]); });
                dispatch_sync(dispatch_get_main_queue(), ^{ report(); });
            }
            exit(0);
        });
        [NSApp run];
    }
}

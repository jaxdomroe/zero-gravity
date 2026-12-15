#import <AppKit/AppKit.h>

#include <cstdio>

#include "app/app_controller.hpp"
#include "control/executor.hpp"

namespace {

/// Developer tool: runs "method {json}" lines from standard input and answers each with a line of JSON.
void runCommands(zg::Executor& executor) {
    char line[65536];
    while (std::fgets(line, sizeof line, stdin)) {
        @autoreleasepool {
            NSString* input = [@(line) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!input.length) continue;
            const NSRange space = [input rangeOfString:@" "];
            NSString* method = space.length ? [input substringToIndex:space.location] : input;
            NSData* json = [space.length ? [input substringFromIndex:space.location] : @"{}" dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary* parameters = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
            if (!parameters) {
                std::printf("Not valid JSON: %s\n", input.UTF8String);
                continue;
            }
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            executor.run(method, parameters, [&](NSDictionary* result) {
                NSData* json = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
                std::printf("%.*s\n", static_cast<int>(json.length), static_cast<const char*>(json.bytes));
                std::fflush(stdout);
                dispatch_semaphore_signal(done);
            });
            dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        }
    }
}

} // namespace

/// A second copy would fight the first one over the keyboard, so it hands over and quits.
bool alreadyRunning() {
    NSString* bundle = NSBundle.mainBundle.bundleIdentifier;
    if (!bundle) return false;
    for (NSRunningApplication* app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle])
        if (app.processIdentifier != getpid()) return true;
    return false;
}

int main(int argc, char** argv) {
    @autoreleasepool {
        NSArray<NSString*>* arguments = NSProcessInfo.processInfo.arguments;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

        if ([arguments containsObject:@"--commands"]) {
            zg::Accessibility::enableEverywhere();
            static zg::CursorOverlay cursor;
            static zg::UserActivity activity;
            static zg::Executor executor(cursor, activity);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                runCommands(executor);
                [NSThread sleepForTimeInterval:0.6];
                dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
            });
            [NSApp run];
            return 0;
        }

        static zg::AppController controller;
        const NSUInteger play = [arguments indexOfObject:@"--play"];
        if (play != NSNotFound) controller.rehearse([arguments subarrayWithRange:NSMakeRange(play + 1, arguments.count - play - 1)]);
        else if (alreadyRunning()) return 0;
        else controller.start();
        [NSApp run];
    }
}

// Says things with the Mac's own voices and checks what gets past the wake phrase, and what always listening hears. Uses the real speech model, but
// neither the microphone nor Claude.

#import <AppKit/AppKit.h>

#include <cstdio>

#include "app/listener.hpp"

namespace {

struct Scene {
    NSString* voice;
    NSString* speech; ///< `[[slnc 2000]]` is a pause of two seconds.
    bool wakes;
    NSString* expected; ///< Has to be in what is handed over, in lower case. Empty: nothing may be handed over.
    bool sleepsAfterwards = false; ///< Stop listening a moment after the first instruction.
    bool alwaysOn = false;         ///< Any word wakes it, not only the phrase.
};

NSString* record(const Scene& scene) {
    NSString* path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"zero-gravity-%@.aiff", NSUUID.UUID.UUIDString]];
    NSTask* say = [NSTask new];
    say.executableURL = [NSURL fileURLWithPath:@"/usr/bin/say"];
    say.arguments = @[ @"-v", scene.voice, @"-o", path, scene.speech ];
    if (![say launchAndReturnError:nil]) return nil;
    [say waitUntilExit];
    return path;
}

void spinUntil(const bool& done) {
    while (!done) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

} // namespace

int main() {
    @autoreleasepool {
        const Scene scenes[] = {
            {@"Samantha", @"Hey Zero Gravity, open Notes.", true, @"notes"},
            {@"Samantha", @"Hey Zero Gravity. [[slnc 2000]] Scroll down.", true, @"scroll down"},
            {@"Daniel", @"Hey Zero Gravity, what time is it?", true, @"what time is it"},
            {@"Karen", @"Hey Zero Gravity, open Safari and go to wikipedia dot org.", true, @"wikipedia"},
            {@"Fred", @"Hey Zero Gravity, scroll down.", true, @"scroll down"},
            {@"Samantha", @"My password is swordfish. [[slnc 3000]] Hey Zero Gravity, scroll down.", true, @"scroll down"},
            {@"Samantha", @"I told them the secret is swordfish and then I said hey Zero Gravity, scroll down.", true, @"scroll down"},
            {@"Samantha", @"Hey Zero Gravity, scroll down. [[slnc 5000]] The secret is swordfish.", true, @"scroll down", true},
            {@"Samantha", @"Open Notes. The secret is swordfish. Stop. Scroll down.", false, @""},
            {@"Daniel", @"In zero gravity, astronauts float around the cabin. Hey, that looks like fun.", false, @""},
            {@"Samantha", @"Open Notes and write a packing list.", true, @"packing list", false, true},
            {@"Daniel", @"[[slnc 1500]] Scroll down.", true, @"scroll down", false, true},
            {@"Karen", @"Hey Zero Gravity, open Safari.", true, @"safari", false, true},
            {@"Samantha", @"[[slnc 3000]]", false, @"", false, true},
        };

        bool done = false;
        bool woke = false, sleeping = false;
        NSMutableString* heard = [NSMutableString string];  // Everything that leaves the listener.
        NSMutableString* instructions = [NSMutableString string];
        const Scene* scene = nullptr;
        zg::Listener* speaking = nullptr;
        zg::Listener listener{{
            .woke = [&] { woke = true; },
            .heard = [&](std::string transcript, float) { if (!transcript.empty()) [heard appendFormat:@"%s | ", transcript.c_str()]; },
            .instruction = [&](zg::Clause clause) {
                [instructions appendFormat:@"%s | ", clause.text.c_str()];
                if (!scene->sleepsAfterwards || sleeping) return;
                sleeping = true;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ speaking->stop(); });
            },
            .paused = [] {},
            .stopWord = [&] { [instructions appendString:@"(stop) | "]; },
            .failed = [&](NSString* problem) { std::printf("%s\n", problem.UTF8String); },
            .ended = [&] { if (sleeping) sleeping = false; else done = true; },
        }};
        speaking = &listener;

        bool ready = false;
        listener.prepare([&](NSString* problem) {
            if (problem) {
                std::printf("The speech model could not be loaded: %s\n", problem.UTF8String);
                std::exit(1);
            }
            ready = true;
        });
        spinUntil(ready);

        int failures = 0, skipped = 0;
        for (const Scene& next : scenes) {
            scene = &next;
            done = woke = sleeping = false;
            [heard setString:@""];
            [instructions setString:@""];
            NSString* recording = record(next);
            if (![NSFileManager.defaultManager fileExistsAtPath:recording]) {
                std::printf("skip %s: the voice %s is not installed\n", next.speech.UTF8String, next.voice.UTF8String);
                ++skipped;
                continue;
            }
            listener.play(recording, true, !next.alwaysOn);
            spinUntil(done);
            [NSFileManager.defaultManager removeItemAtPath:recording error:nil];

            NSString* out = [heard stringByAppendingString:instructions].lowercaseString;
            const bool ok = woke == next.wakes && ![out containsString:@"swordfish"] && (next.alwaysOn || ![out containsString:@"gravity"]) &&
                            (next.expected.length ? [instructions.lowercaseString containsString:next.expected] : out.length == 0);
            failures += !ok;
            std::printf("%s %s: %s\n     %s, handed over: %s\n", ok ? "ok  " : "FAIL", next.voice.UTF8String, next.speech.UTF8String,
                        woke ? "woke" : "slept", instructions.UTF8String);
            if (!ok) std::printf("     heard: %s\n", heard.UTF8String);
            std::fflush(stdout);
        }
        std::printf("\n%zu scenes, %d failures, %d skipped\n", std::size(scenes), failures, skipped);
        return failures ? 1 : 0;
    }
}

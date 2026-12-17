#include "app/app_controller.hpp"

#import <ServiceManagement/ServiceManagement.h>

#include <algorithm>
#include <cstdio>
#include <optional>

#include "app/agent_process.hpp"
#include "app/listener.hpp"
#include "app/permissions.hpp"
#include "app/settings.hpp"
#include "app/talk_key.hpp"
#include "control/executor.hpp"
#include "ui/hud.hpp"
#include "ui/theme.hpp"
#include "ui/welcome.hpp"

@interface ZGMenuTarget : NSObject <NSMenuDelegate>
@property(copy) void (^onOpen)(NSMenu*);
@end
@implementation ZGMenuTarget
- (void)menuNeedsUpdate:(NSMenu*)menu {
    if (self.onOpen) self.onOpen(menu);
}
@end

/// Opening the app again shows its window. A full menu bar hides our icon, so that must not be the only way in.
@interface ZGAppDelegate : NSObject <NSApplicationDelegate>
@property(copy) void (^onReopen)(void);
@end
@implementation ZGAppDelegate
- (BOOL)applicationShouldHandleReopen:(NSApplication*)app hasVisibleWindows:(BOOL)visible {
    if (self.onReopen) self.onReopen();
    return NO;
}
@end

@interface ZGMenuItem : NSMenuItem
@property(copy) void (^onChoose)(void);
@end
@implementation ZGMenuItem
- (void)choose {
    if (self.onChoose) self.onChoose();
}
@end

namespace zg {
namespace {

/// Hands-free listening ends by itself when nobody has said anything for this long.
constexpr double kNobodyTalking = 25;

/// After the wake phrase it ends much sooner, because nobody is holding a key or thinking of switching it off.
constexpr double kNobodyTalkingAfterWaking = 6;

/// How often to see whether it can, and still does, listen for the wake phrase.
constexpr double kWakeCheck = 2;

/// How long the cursor stays after the work is done.
constexpr double kLinger = 3;

/// The menu bar icon: the agent's cursor.
NSImage* menuIcon() {
    NSImage* image = [NSImage imageWithSize:NSMakeSize(18, 18)
                                    flipped:NO
                             drawingHandler:^BOOL(NSRect) {
                                 NSBezierPath* path = [NSBezierPath bezierPath];
                                 [path moveToPoint:NSMakePoint(3.5, 15.5)];
                                 [path lineToPoint:NSMakePoint(7.2, 2.6)];
                                 [path lineToPoint:NSMakePoint(9.9, 7.9)];
                                 [path lineToPoint:NSMakePoint(15.6, 9.4)];
                                 [path closePath];
                                 path.lineJoinStyle = NSLineJoinStyleRound;
                                 path.lineWidth = 1.8;
                                 [NSColor.blackColor set];
                                 [path stroke];
                                 [path fill];
                                 return YES;
                             }];
    [image setTemplate:YES]; // "template" is a C++ keyword.
    return image;
}

} // namespace

struct AppController::Impl {
    zg::Hud hud;
    AgentProcess agent{[this](NSDictionary* message) { received(message); }};
    Listener listener{{
        .woke = [this] { wokeUp(); },
        .heard = [this](std::string transcript, float level) { heard(transcript, level); },
        .instruction = [this](Clause clause) { instruction(clause); },
        .paused = [this] { speechPaused(); },
        .stopWord = [this] { stopEverything(); },
        .failed = [this](NSString* problem) { hud.problem(problem, nil, nullptr); },
        .ended = [this] { listeningEnded(); },
    }};
    // These need the Accessibility permission, so they only exist once it has been given.
    std::optional<CursorOverlay> cursor;
    std::optional<UserActivity> activity;
    std::optional<Executor> executor;
    std::optional<TalkKey> talkKey;
    std::optional<Welcome> welcome;

    NSStatusItem* statusItem;
    ZGMenuTarget* menuTarget = [ZGMenuTarget new];
    ZGAppDelegate* appDelegate = [ZGAppDelegate new];
    NSMutableArray<NSDictionary*>* waiting = [NSMutableArray array]; ///< Commands that came before there was an executor.
    bool speechReady = false, signedIn = false, accountKnown = false, working = false;
    settings::Listening listening = settings::listening();
    bool awake = false;  ///< Listening because of the wake phrase.
    bool locked = false; ///< Somebody at the lock screen must not be able to use this Mac by talking to it.
    CFTimeInterval workEnded = 0;
    NSTimer* wakeCheck;
    NSString* plan = @"";
    NSDictionary* choices; ///< Which models and efforts to offer, and the defaults. From the agent.
    uint64_t workNumber = 0;

    NSArray<NSString*>* recordings;
    bool tracing = getenv("ZERO_GRAVITY_TRACE") != nullptr;

    void trace(NSString* format, ...) __attribute__((format(__NSString__, 2, 3)));

    void startControl() {
        Accessibility::enableEverywhere();
        cursor.emplace();
        activity.emplace();
        executor.emplace(*cursor, *activity);
        activity->onEscape = [this] {
            if (working || awake) stopEverything();
        };
        talkKey.emplace(TalkKey::Events{
            .begin = [this] { listen(); },
            .end = [this] {
                // Letting go means the sentence is over. Say so first: the last words still take a moment to be
                // transcribed, and the screen can be read meanwhile.
                if (listener.listening()) speechPaused();
                listener.stop();
            },
            .abandon = [this] { listener.abandon(); },
            .switchMode = [this] { setAutomatic(!settings::automatic()); },
        });
        for (NSDictionary* message in waiting) received(message);
        [waiting removeAllObjects];
        updateWakePhrase();
    }

    /// Waits for the wake phrase if the user wants that and everything it takes is there.
    /// @return nil, or why the microphone could not be opened.
    NSString* updateWakePhrase() {
        if (recordings) return nil;
        const bool waiting = listening != settings::Listening::PushToTalk;
        if (waiting && !wakeCheck) {
            wakeCheck = [NSTimer scheduledTimerWithTimeInterval:kWakeCheck repeats:YES block:^(NSTimer*) {
                updateWakePhrase();
                listener.checkMicrophone();
            }];
            wakeCheck.tolerance = kWakeCheck / 2;
        } else if (!waiting) {
            [wakeCheck invalidate];
            wakeCheck = nil;
        }
        const bool able = speechReady && signedIn && executor && !locked && permissions::granted(permissions::Kind::Microphone);
        if (awake && (locked || !waiting)) listener.abandon();
        return listener.waitForWakePhrase(waiting && able, listening == settings::Listening::WakePhrase);
    }

    void setListening(settings::Listening chosen) {
        if (NSString* problem = settings::setListening(chosen)) {
            hud.problem(problem, nil, nullptr);
        } else {
            listening = chosen;
            agent.send(@{@"type" : @"settings"});
            const bool on = chosen != settings::Listening::PushToTalk;
            if (on && !permissions::granted(permissions::Kind::Microphone)) permissions::request(permissions::Kind::Microphone);
            if (NSString* unavailable = updateWakePhrase()) hud.problem(unavailable, nil, nullptr);
        }
        welcome->refresh();
    }

    /// What can be chosen for `model` or `effort`, the default first.
    std::vector<Welcome::Pick::Item> choicesFor(NSString* key) {
        NSString* list = [key isEqual:@"model"] ? @"models" : @"efforts";
        NSString* fallback = choices[@"defaults"][key];
        NSString* name = fallback;
        std::vector<Welcome::Pick::Item> items{{nil, @"Default"}};
        for (NSDictionary* choice in choices[list]) {
            items.push_back({choice[@"id"], choice[@"name"]});
            if ([choice[@"id"] isEqual:fallback]) name = choice[@"name"];
        }
        if (name) items[0].label = [NSString stringWithFormat:@"Default (%@)", name];
        return items;
    }

    /// Saves a setting that the agent reads, and has it read again.
    void choose(NSString* key, NSString* value) {
        if (NSString* problem = settings::set(key, value)) hud.problem(problem, nil, nullptr);
        else agent.send(@{@"type" : @"settings"});
        welcome->refresh();
    }

    NSMenuItem* chooserMenu(NSString* title, NSString* key) {
        NSMenuItem* parent = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        NSMenu* submenu = [NSMenu new];
        NSString* current = settings::word(key);
        for (const Welcome::Pick::Item& choice : choicesFor(key)) {
            NSString* value = choice.value;
            ZGMenuItem* entry = item(choice.label, ^{ choose(key, value); });
            entry.state = value == current || [value isEqual:current] ? NSControlStateValueOn : NSControlStateValueOff;
            [submenu addItem:entry];
        }
        parent.submenu = submenu;
        return parent;
    }

    void setAutomatic(bool on) {
        if (NSString* problem = settings::setAutomatic(on)) {
            hud.problem(problem, nil, nullptr);
            return;
        }
        agent.send(@{@"type" : @"settings"});
        hud.say(on ? @"Automatic mode. It no longer asks before sending, deleting or installing. It still asks before spending money or deleting for good."
                   : @"Manual mode. It asks before sending, deleting or installing anything you didn't ask for yourself.");
        welcome->refresh();
    }

    void wokeUp() {
        awake = true;
        trace(@"woke up");
        startedListening();
    }

    void watchLockScreen() {
        auto watch = [this](NSNotificationCenter* center, NSString* name, bool away) {
            [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification*) {
                locked = away;
                updateWakePhrase();
            }];
        };
        watch(NSDistributedNotificationCenter.defaultCenter, @"com.apple.screenIsLocked", true);
        watch(NSDistributedNotificationCenter.defaultCenter, @"com.apple.screenIsUnlocked", false);
        watch(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceSessionDidResignActiveNotification, true);
        watch(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceSessionDidBecomeActiveNotification, false);
    }

    void listen() {
        if (listener.listening()) return;
        if (!permissions::granted(permissions::Kind::Microphone) || (accountKnown && !signedIn)) {
            welcome->show();
            return;
        }
        if (!speechReady) {
            hud.problem(@"Still getting speech recognition ready. One moment…", nil, nullptr);
            return;
        }
        listener.start();
        if (!listener.listening()) return;
        startedListening();
    }

    void startedListening() {
        hud.listening(true);
        agent.send(@{@"type" : @"listening", @"on" : @YES});
        updateIcon();
    }

    void listeningEnded() {
        awake = false;
        if (talkKey) talkKey->reset();
        hud.listening(false);
        agent.send(@{@"type" : @"listening", @"on" : @NO});
        updateIcon();
        trace(@"listening ended");
    }

    void heard(const std::string& transcript, float level) {
        if (!listener.listening()) return;
        hud.heard(@(transcript.c_str()), level);
        if (recordings || working) return;
        // Leave time to answer or go on after a long piece of work, too.
        const bool over = awake ? std::min(listener.silence(), CACurrentMediaTime() - workEnded) > kNobodyTalkingAfterWaking
                                : listener.silence() > kNobodyTalking;
        if (over) listener.stop();
    }

    void instruction(const Clause& clause) {
        trace(@">>> %s", clause.text.c_str());
        agent.send(@{@"type" : @"speech", @"text" : @(clause.text.c_str())});
    }

    /// Lets the agent read the screen while the instruction is still on its way, rather than after it arrives.
    void speechPaused() {
        trace(@"paused");
        agent.send(@{@"type" : @"speech_paused"});
    }

    void stopEverything() {
        if (executor) executor->stop();
        agent.send(@{@"type" : @"stop"});
        if (awake) listener.abandon(); // Nobody is holding a key, so "stop" has to mean listening as well.
        hud.closeQuestion();
        if (working) hud.say(@"Stopped.");
        trace(@"stop");
    }

    void received(NSDictionary* message) {
        NSString* type = message[@"type"];
        if ([type isEqual:@"do"]) {
            if (!executor) {
                [waiting addObject:message];
                return;
            }
            const CFTimeInterval started = CACurrentMediaTime();
            NSString* method = message[@"method"];
            executor->run(method, message[@"parameters"], [this, message, method, started](NSDictionary* result) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (![method isEqual:@"type_add"] && ![method isEqual:@"apps"])
                        trace(@"    %@ %@ %@ %.0f ms", method, message[@"parameters"], [result[@"ok"] boolValue] ? @"ok" : result[@"error"],
                              (CACurrentMediaTime() - started) * 1000);
                    agent.send(@{@"type" : @"result", @"id" : message[@"id"], @"result" : result});
                });
            });
            return;
        }
        if (![type isEqual:@"status"]) trace(@"%@", message);
        if ([type isEqual:@"ready"]) {
            choices = message[@"choices"];
            welcome->refresh();
        } else if ([type isEqual:@"account"]) {
            accountKnown = true;
            signedIn = [message[@"signedIn"] boolValue];
            plan = message[@"plan"];
            if (!signedIn && !recordings) welcome->show();
            updateWakePhrase();
            if (recordings) rehearseNext();
        } else if ([type isEqual:@"status"]) {
            status(message[@"state"], message[@"label"]);
        } else if ([type isEqual:@"say"]) {
            hud.say(message[@"text"]);
        } else if ([type isEqual:@"confirm"]) {
            NSNumber* number = message[@"id"];
            hud.ask(message[@"title"], message[@"detail"], [this, number](bool allow) {
                agent.send(@{@"type" : @"answer", @"id" : number, @"allow" : @(allow)});
            });
        } else if ([type isEqual:@"confirm_done"]) {
            hud.closeQuestion();
        } else if ([type isEqual:@"problem"]) {
            const bool signIn = [message[@"kind"] isEqual:@"signed_out"];
            hud.problem(message[@"message"], signIn ? @"Sign In" : nil, [this] { agent.send(@{@"type" : @"sign_in"}); });
        }
    }

    void status(NSString* state, NSString* label) {
        const bool idle = [state isEqual:@"idle"];
        if (working && idle) workEnded = CACurrentMediaTime();
        working = !idle;
        const uint64_t number = ++workNumber;
        hud.activity(idle ? Hud::Activity::None : [state isEqual:@"acting"] ? Hud::Activity::Acting : Hud::Activity::Thinking, label);
        updateIcon();
        if (!cursor) return;
        cursor->setMood([state isEqual:@"thinking"] ? CursorOverlay::Mood::Thinking : CursorOverlay::Mood::Idle);
        if (!idle) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(kLinger * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (number != workNumber) return;
            cursor->hide();
            if (recordings && !listener.listening()) rehearseNext();
        });
    }

    void updateIcon() { statusItem.button.contentTintColor = listener.listening() || working ? theme::accent() : nil; }

    ZGMenuItem* item(NSString* title, void (^action)(void)) {
        ZGMenuItem* item = [[ZGMenuItem alloc] initWithTitle:title action:action ? @selector(choose) : nil keyEquivalent:@""];
        item.target = item;
        item.onChoose = action;
        return item;
    }

    void fillMenu(NSMenu* menu) {
        [menu removeAllItems];
        [menu addItem:item(@"Hold the right ⌥ key and talk", nil)];
        [menu addItem:item(@"Tap it twice to talk hands-free", nil)];
        [menu addItem:NSMenuItem.separatorItem];
        if (listener.listening()) [menu addItem:item(@"Stop Listening", ^{ listener.stop(); })];
        else [menu addItem:item(@"Start Listening", ^{ listen(); })];
        if (working) [menu addItem:item(@"Stop Working (Esc)", ^{ stopEverything(); })];
        [menu addItem:NSMenuItem.separatorItem];
        using settings::Listening;
        for (auto [way, title] : {std::pair{Listening::PushToTalk, @"Push to Talk"}, std::pair{Listening::WakePhrase, @"Listen for “Hey Zero Gravity”"},
                                  std::pair{Listening::AlwaysOn, @"Always Listening"}}) {
            const Listening chosen = way; // Blocks cannot capture structured bindings.
            ZGMenuItem* choice = item(title, ^{ setListening(chosen); });
            choice.state = listening == chosen ? NSControlStateValueOn : NSControlStateValueOff;
            [menu addItem:choice];
        }
        [menu addItem:NSMenuItem.separatorItem];
        const bool automatic = settings::automatic();
        ZGMenuItem* manual = item(@"Manual: Asks Before Sending or Deleting", ^{ setAutomatic(false); });
        manual.state = automatic ? NSControlStateValueOff : NSControlStateValueOn;
        [menu addItem:manual];
        ZGMenuItem* automaticItem = item(@"Automatic: Asks Only Before Paying or Erasing", ^{ setAutomatic(true); });
        automaticItem.state = automatic ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:automaticItem];
        [menu addItem:item(@"Hold right ⌘ and tap right ⌥ to switch", nil)];
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:chooserMenu(@"Model", @"model")];
        [menu addItem:chooserMenu(@"Effort", @"effort")];
        [menu addItem:NSMenuItem.separatorItem];
        if (signedIn) [menu addItem:item([NSString stringWithFormat:@"Signed in to Claude (%@)", plan.length ? plan.capitalizedString : @"plan"], nil)];
        else [menu addItem:item(@"Sign In to Claude…", ^{ agent.send(@{@"type" : @"sign_in"}); })];
        [menu addItem:item(@"Settings…", ^{ welcome->show(); })];
        SMAppService* login = SMAppService.mainAppService;
        ZGMenuItem* atLogin = item(@"Open at Login", ^{
            NSError* error = nil;
            if (login.status == SMAppServiceStatusEnabled) [login unregisterAndReturnError:&error];
            else [login registerAndReturnError:&error];
            if (error) hud.problem(error.localizedDescription, nil, nullptr);
        });
        atLogin.state = login.status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:atLogin];
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:item(@"Quit Zero Gravity", ^{ [NSApp terminate:nil]; })];
    }

    void makeMenu() {
        statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        statusItem.button.image = menuIcon();
        statusItem.button.toolTip = @"Zero Gravity";
        NSMenu* menu = [NSMenu new];
        menuTarget.onOpen = ^(NSMenu* opened) { fillMenu(opened); };
        menu.delegate = menuTarget;
        statusItem.menu = menu;
    }

    void makeWelcome() {
        using permissions::Kind;
        auto permission = [](Kind kind, NSString* symbol, NSString* title, NSString* why) {
            return Welcome::Step{symbol, title, why, @"Allow…", [kind] { return permissions::granted(kind); }, [kind] { permissions::request(kind); }};
        };
        std::vector<Welcome::Step> steps{
            permission(Kind::Microphone, @"mic.fill", @"Microphone", @"To hear you. This Mac turns your voice into text, and only the text of what you say to Zero Gravity is sent to Claude."),
            permission(Kind::Accessibility, @"cursorarrow.rays", @"Accessibility", @"To read, click and type in the app it is working in. Claude is sent what that app shows."),
            permission(Kind::ScreenRecording, @"rectangle.dashed.badge.record", @"Screen Recording",
                       @"To show Claude pictures and drawings that cannot be read as text. Zero Gravity does not keep them."),
            {@"person.crop.circle.fill", @"Claude", @"Sign in with your own Claude account. Zero Gravity uses the plan you already have.", @"Sign In…",
             [this] { return signedIn; }, [this] { agent.send(@{@"type" : @"sign_in"}); }},
        };
        std::vector<Welcome::Option> options;
        auto pick = [this](NSString* key, NSString* symbol, NSString* title, NSString* why) {
            return Welcome::Pick{symbol, title, why, [this, key] { return choicesFor(key); }, [key] { return settings::word(key); },
                                 [this, key](NSString* value) { choose(key, value); }};
        };
        std::vector<Welcome::Pick> picks{
            {@"waveform", @"Listening",
             @"Push to talk: only while you hold the right ⌥ key. “Hey Zero Gravity”: also when you say that first; nothing said before it "
             @"leaves this Mac. Always on: everything it hears is sent to Claude as text, including what you say to other people.",
             [] {
                 return std::vector<Welcome::Pick::Item>{{nil, @"Push to talk"}, {@"wake_phrase", @"“Hey Zero Gravity”"}, {@"always_on", @"Always on"}};
             },
             [this]() -> NSString* {
                 return listening == settings::Listening::AlwaysOn ? @"always_on" : listening == settings::Listening::WakePhrase ? @"wake_phrase" : nil;
             },
             [this](NSString* value) {
                 setListening([value isEqual:@"always_on"]     ? settings::Listening::AlwaysOn
                              : [value isEqual:@"wake_phrase"] ? settings::Listening::WakePhrase
                                                               : settings::Listening::PushToTalk);
             }},
            {@"checkmark.shield", @"Mode",
             @"Manual asks before sending, deleting or installing anything you didn’t ask for. Automatic only asks before spending money or "
             @"deleting for good. Hold the right ⌘ key and tap the right ⌥ key to switch.",
             [] { return std::vector<Welcome::Pick::Item>{{nil, @"Manual"}, {@"automatic", @"Automatic"}}; },
             [] { return settings::automatic() ? @"automatic" : nil; }, [this](NSString* value) { setAutomatic(value != nil); }},
            pick(@"model", @"cpu", @"Model", @"Which Claude model decides what to do. Larger models are slower and use more of your plan."),
            pick(@"effort", @"gauge.with.dots.needle.33percent", @"Effort",
                 @"How long Claude may think before it acts. Higher is slower, and only worth it for hard requests."),
        };
        welcome.emplace(std::move(steps), std::move(options), std::move(picks));
    }

    void rehearseNext() {
        if (!speechReady || !signedIn || !executor || listener.listening() || working) return;
        if (!recordings.count) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
            return;
        }
        NSString* next = recordings.firstObject;
        recordings = [recordings subarrayWithRange:NSMakeRange(1, recordings.count - 1)];
        trace(@"=== %@", next.lastPathComponent);
        startedListening();
        listener.play(next);
    }
};

void AppController::Impl::trace(NSString* format, ...) {
    if (!tracing) return;
    static const CFTimeInterval begin = CACurrentMediaTime();
    va_list arguments;
    va_start(arguments, format);
    NSString* line = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    line = [[line componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    while ([line containsString:@"  "] && ![line hasPrefix:@"  "]) line = [line stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    std::printf("%6.2f %s\n", CACurrentMediaTime() - begin, line.UTF8String);
    std::fflush(stdout);
}

AppController::AppController() : impl_(std::make_unique<Impl>()) {}
AppController::~AppController() = default;

void AppController::start() {
    Impl* impl = impl_.get();
    impl->makeMenu();
    impl->makeWelcome();
    impl->appDelegate.onReopen = ^{ impl->welcome->show(); };
    NSApp.delegate = impl->appDelegate;
    impl->agent.start();
    impl->listener.prepare([impl](NSString* problem) {
        impl->speechReady = !problem;
        impl->trace(@"speech ready");
        if (problem) impl->hud.problem(problem, nil, nullptr);
        if (permissions::granted(permissions::Kind::Microphone)) impl->listener.warmUp();
        impl->updateWakePhrase();
        if (impl->recordings) impl->rehearseNext();
    });
    impl->watchLockScreen();
    if (permissions::granted(permissions::Kind::Accessibility)) {
        impl->startControl();
    } else {
        [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
            if (!permissions::granted(permissions::Kind::Accessibility)) return;
            [timer invalidate];
            impl->startControl();
        }];
    }
    if (!permissions::granted(permissions::Kind::Accessibility) || !permissions::granted(permissions::Kind::Microphone)) impl->welcome->show();
}

void AppController::rehearse(NSArray<NSString*>* recordings) {
    impl_->recordings = recordings;
    start();
}

} // namespace zg

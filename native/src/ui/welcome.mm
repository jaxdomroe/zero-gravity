#include "ui/welcome.hpp"

#include <algorithm>

#include "ui/theme.hpp"

@interface ZGActionButton : NSButton
@property(copy) void (^onPress)(void);
@end
@implementation ZGActionButton
- (void)pressed {
    if (self.onPress) self.onPress();
}
@end

@interface ZGSwitch : NSSwitch
@property(copy) void (^onFlip)(bool on);
@end
@implementation ZGSwitch
- (void)flipped {
    if (self.onFlip) self.onFlip(self.state == NSControlStateValueOn);
}
@end

@interface ZGPopUp : NSPopUpButton
@property(copy) void (^onPick)(NSString* value);
@end
@implementation ZGPopUp
- (void)picked {
    if (self.onPick) self.onPick(self.selectedItem.representedObject);
}
@end

namespace zg {
namespace {

constexpr CGFloat kWidth = 630; ///< Leaves room for “Default (Sonnet 5.5)” beside the explanations.

NSTextField* text(NSString* string, NSFont* font, NSColor* color) {
    NSTextField* label = [NSTextField wrappingLabelWithString:string];
    label.font = font;
    label.textColor = color;
    label.selectable = NO;
    return label;
}

/// A symbol and an explanation on the left, and something to press on the right.
NSStackView* makeRow(NSString* symbol, NSString* title, NSString* why, NSArray<NSView*>* controls) {
    NSImageView* icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] ?: [NSImage new]];
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:20 weight:NSFontWeightMedium];
    icon.contentTintColor = theme::accent();
    [icon.widthAnchor constraintEqualToConstant:34].active = YES;

    NSStackView* words = [NSStackView stackViewWithViews:@[
        text(title, [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], NSColor.labelColor),
        text(why, [NSFont systemFontOfSize:12.5], NSColor.secondaryLabelColor)
    ]];
    words.orientation = NSUserInterfaceLayoutOrientationVertical;
    words.alignment = NSLayoutAttributeLeading;
    words.spacing = 2;
    [words.widthAnchor constraintEqualToConstant:320].active = YES;

    NSStackView* line = [NSStackView stackViewWithViews:@[ icon, words ]];
    line.spacing = 12;
    line.distribution = NSStackViewDistributionGravityAreas;
    NSStackView* ending = [NSStackView stackViewWithViews:controls];
    [ending setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [line addView:ending inGravity:NSStackViewGravityTrailing];
    [line.widthAnchor constraintEqualToConstant:kWidth - 68].active = YES;
    return line;
}

} // namespace

struct Welcome::Impl {
    struct Row {
        Step step;
        ZGActionButton* button;
        NSImageView* tick;
    };
    struct Choice {
        Option option;
        ZGSwitch* control;
    };
    struct Chooser {
        Pick pick;
        ZGPopUp* control;
    };
    NSWindow* window;
    std::vector<Row> rows;
    std::vector<Choice> choices;
    std::vector<Chooser> choosers;
    NSTextField* footer;
    NSTimer* timer;

    void refresh() {
        bool all = true;
        for (Row& row : rows) {
            const bool done = row.step.done();
            all = all && done;
            row.button.hidden = done;
            row.tick.hidden = !done;
        }
        for (Choice& choice : choices) choice.control.state = choice.option.on() ? NSControlStateValueOn : NSControlStateValueOff;
        for (Chooser& chooser : choosers) fill(chooser);
        footer.stringValue = all ? @"You’re all set. Hold the right Option key (⌥) and say “Open Safari and go to wikipedia.org”."
                                 : @"These permissions stay in your hands. You can change them any time in System Settings › Privacy & Security.";
        footer.textColor = all ? theme::accent() : NSColor.secondaryLabelColor;
        footer.font = [NSFont systemFontOfSize:13 weight:all ? NSFontWeightSemibold : NSFontWeightRegular];
    }

    /// Lists the items, adding the current value if it is not one of them because it was typed into settings.json.
    static void fill(Chooser& chooser) {
        std::vector<Pick::Item> items = chooser.pick.items();
        NSString* current = chooser.pick.current();
        const bool listed = std::any_of(items.begin(), items.end(), [&](const Pick::Item& item) {
            return item.value == current || [item.value isEqualToString:current];
        });
        if (!listed) items.push_back({current, current});
        NSPopUpButton* popUp = chooser.control;
        bool same = popUp.numberOfItems == static_cast<NSInteger>(items.size());
        for (size_t i = 0; same && i < items.size(); ++i) {
            NSMenuItem* shown = [popUp itemAtIndex:static_cast<NSInteger>(i)];
            same = [shown.title isEqualToString:items[i].label] && (shown.representedObject == items[i].value || [shown.representedObject isEqual:items[i].value]);
        }
        if (!same) {
            [popUp removeAllItems];
            for (const Pick::Item& item : items) {
                NSMenuItem* entry = [[NSMenuItem alloc] initWithTitle:item.label action:nil keyEquivalent:@""];
                entry.representedObject = item.value;
                [popUp.menu addItem:entry];
            }
        }
        for (NSMenuItem* entry in popUp.itemArray)
            if (entry.representedObject == current || [entry.representedObject isEqual:current]) [popUp selectItem:entry];
    }
};

Welcome::Welcome(std::vector<Step> steps, std::vector<Option> options, std::vector<Pick> picks) : impl_(std::make_unique<Impl>()) {
    Impl* impl = impl_.get();
    NSStackView* page = [NSStackView new];
    page.orientation = NSUserInterfaceLayoutOrientationVertical;
    page.alignment = NSLayoutAttributeLeading;
    page.spacing = 18;
    page.edgeInsets = NSEdgeInsetsMake(34, 34, 28, 34);

    NSStackView* heading = [NSStackView new];
    heading.orientation = NSUserInterfaceLayoutOrientationVertical;
    heading.alignment = NSLayoutAttributeLeading;
    heading.spacing = 4;
    [heading addArrangedSubview:text(@"Welcome to Zero Gravity", [NSFont systemFontOfSize:24 weight:NSFontWeightBold], NSColor.labelColor)];
    [heading addArrangedSubview:text(@"Say what you want done, and watch it happen while you keep working.", [NSFont systemFontOfSize:14],
                                     NSColor.secondaryLabelColor)];
    [page addArrangedSubview:heading];

    for (Step& step : steps) {
        Impl::Row row{std::move(step), nil, nil};
        row.button = [ZGActionButton new];
        row.button.title = row.step.button;
        row.button.bezelStyle = NSBezelStylePush;
        row.button.target = row.button;
        row.button.action = @selector(pressed);
        auto act = row.step.act;
        row.button.onPress = ^{ act(); };
        row.tick = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"checkmark.circle.fill" accessibilityDescription:@"Done"]];
        row.tick.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:20 weight:NSFontWeightMedium];
        row.tick.contentTintColor = NSColor.systemGreenColor;

        [page addArrangedSubview:makeRow(row.step.symbol, row.step.title, row.step.why, @[ row.button, row.tick ])];
        impl->rows.push_back(std::move(row));
    }
    if (!options.empty() || !picks.empty()) {
        NSBox* divider = [NSBox new];
        divider.boxType = NSBoxSeparator;
        [divider.widthAnchor constraintEqualToConstant:kWidth - 68].active = YES;
        [page addArrangedSubview:divider];
    }
    for (Option& option : options) {
        ZGSwitch* control = [ZGSwitch new];
        control.target = control;
        control.action = @selector(flipped);
        control.accessibilityLabel = option.title;
        auto change = option.change;
        control.onFlip = ^(bool on) { change(on); };
        [page addArrangedSubview:makeRow(option.symbol, option.title, option.why, @[ control ])];
        impl->choices.push_back({std::move(option), control});
    }
    for (Pick& pick : picks) {
        ZGPopUp* control = [[ZGPopUp alloc] initWithFrame:NSZeroRect pullsDown:NO];
        control.target = control;
        control.action = @selector(picked);
        control.accessibilityLabel = pick.title;
        auto change = pick.change;
        control.onPick = ^(NSString* value) { change(value); };
        [page addArrangedSubview:makeRow(pick.symbol, pick.title, pick.why, @[ control ])];
        impl->choosers.push_back({std::move(pick), control});
    }
    impl->footer = text(@"", [NSFont systemFontOfSize:13], NSColor.secondaryLabelColor);
    [impl->footer.widthAnchor constraintEqualToConstant:380].active = YES;
    ZGActionButton* quit = [ZGActionButton new];
    quit.title = @"Quit";
    quit.bezelStyle = NSBezelStylePush;
    quit.target = quit;
    quit.action = @selector(pressed);
    quit.onPress = ^{ [NSApp terminate:nil]; };
    NSStackView* last = [NSStackView stackViewWithViews:@[ impl->footer ]];
    last.distribution = NSStackViewDistributionGravityAreas;
    [last addView:quit inGravity:NSStackViewGravityTrailing];
    [last.widthAnchor constraintEqualToConstant:kWidth - 68].active = YES;
    [page addArrangedSubview:last];

    impl->window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kWidth, 400)
                                               styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    impl->window.title = @"Zero Gravity";
    impl->window.titlebarAppearsTransparent = YES;
    impl->window.titleVisibility = NSWindowTitleHidden;
    impl->window.movableByWindowBackground = YES;
    impl->window.releasedWhenClosed = NO;
    impl->window.contentView = page;
    impl->refresh();
    [impl->window setContentSize:NSMakeSize(kWidth, page.fittingSize.height)];
    [impl->window center];
}

Welcome::~Welcome() {
    [impl_->timer invalidate];
    [impl_->window orderOut:nil];
}

void Welcome::show() {
    Impl* impl = impl_.get();
    impl->refresh();
    if (!impl->timer)
        impl->timer = [NSTimer scheduledTimerWithTimeInterval:0.7 repeats:YES block:^(NSTimer*) {
            if (impl->window.visible) impl->refresh();
        }];
    [NSApp activateIgnoringOtherApps:YES];
    [impl->window makeKeyAndOrderFront:nil];
}

void Welcome::refresh() { impl_->refresh(); }

bool Welcome::incomplete() const {
    return std::any_of(impl_->rows.begin(), impl_->rows.end(), [](const Impl::Row& row) { return !row.step.done(); });
}

} // namespace zg

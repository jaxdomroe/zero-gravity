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

namespace zg {
namespace {

constexpr CGFloat kWidth = 560;

NSTextField* text(NSString* string, NSFont* font, NSColor* color) {
    NSTextField* label = [NSTextField wrappingLabelWithString:string];
    label.font = font;
    label.textColor = color;
    label.selectable = NO;
    return label;
}

} // namespace

struct Welcome::Impl {
    struct Row {
        Step step;
        ZGActionButton* button;
        NSImageView* tick;
    };
    NSWindow* window;
    std::vector<Row> rows;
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
        footer.stringValue = all ? @"You’re all set. Hold the right Option key (⌥) and say “Open Safari and go to wikipedia.org”."
                                 : @"These switches stay in your hands. You can change them any time in System Settings › Privacy & Security.";
        footer.textColor = all ? theme::accent() : NSColor.secondaryLabelColor;
        footer.font = [NSFont systemFontOfSize:13 weight:all ? NSFontWeightSemibold : NSFontWeightRegular];
    }
};

Welcome::Welcome(std::vector<Step> steps) : impl_(std::make_unique<Impl>()) {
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
        NSImageView* icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:row.step.symbol accessibilityDescription:nil] ?: [NSImage new]];
        icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:20 weight:NSFontWeightMedium];
        icon.contentTintColor = theme::accent();
        [icon.widthAnchor constraintEqualToConstant:34].active = YES;

        NSStackView* words = [NSStackView stackViewWithViews:@[
            text(row.step.title, [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], NSColor.labelColor),
            text(row.step.why, [NSFont systemFontOfSize:12.5], NSColor.secondaryLabelColor)
        ]];
        words.orientation = NSUserInterfaceLayoutOrientationVertical;
        words.alignment = NSLayoutAttributeLeading;
        words.spacing = 2;
        [words.widthAnchor constraintEqualToConstant:320].active = YES;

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

        NSStackView* line = [NSStackView stackViewWithViews:@[ icon, words ]];
        line.spacing = 12;
        line.distribution = NSStackViewDistributionGravityAreas;
        NSStackView* ending = [NSStackView stackViewWithViews:@[ row.button, row.tick ]];
        [ending setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [line addView:ending inGravity:NSStackViewGravityTrailing];
        [line.widthAnchor constraintEqualToConstant:kWidth - 68].active = YES;
        [page addArrangedSubview:line];
        impl->rows.push_back(std::move(row));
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

bool Welcome::incomplete() const {
    return std::any_of(impl_->rows.begin(), impl_->rows.end(), [](const Impl::Row& row) { return !row.step.done(); });
}

} // namespace zg

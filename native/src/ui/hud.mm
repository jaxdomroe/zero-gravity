#include "ui/hud.hpp"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>

#include "ui/theme.hpp"

/// Five bars that follow the voice, or ripple by themselves while Claude is at work.
@interface ZGIndicator : NSView
@property(nonatomic) float level;
@property(nonatomic) BOOL working;
@end

@implementation ZGIndicator {
    NSMutableArray<CALayer*>* _bars;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    self.wantsLayer = YES;
    _bars = [NSMutableArray array];
    for (int i = 0; i < 5; ++i) {
        CALayer* bar = [CALayer layer];
        bar.backgroundColor = zg::theme::accent().CGColor;
        bar.cornerRadius = 1.75;
        bar.bounds = CGRectMake(0, 0, 3.5, 5);
        bar.position = CGPointMake(3 + i * 6, frame.size.height / 2);
        [self.layer addSublayer:bar];
        [_bars addObject:bar];
    }
    return self;
}

- (void)setLevel:(float)level {
    _level = level;
    if (_working) return;
    static const CGFloat shape[] = {0.5, 0.8, 1, 0.75, 0.45};
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.09];
    for (int i = 0; i < 5; ++i) {
        const CGFloat wobble = 0.75 + 0.25 * sin(CACurrentMediaTime() * 9 + i * 1.7);
        _bars[i].bounds = CGRectMake(0, 0, 3.5, 5 + 19 * std::min(1.0, level * 1.3) * shape[i] * wobble);
    }
    [CATransaction commit];
}

- (void)setWorking:(BOOL)working {
    if (_working == working) return;
    _working = working;
    for (int i = 0; i < 5; ++i) {
        [_bars[i] removeAllAnimations];
        _bars[i].bounds = CGRectMake(0, 0, 3.5, 5);
        if (!working) continue;
        CAKeyframeAnimation* ripple = [CAKeyframeAnimation animationWithKeyPath:@"bounds.size.height"];
        ripple.values = @[ @5, @15, @5, @5 ];
        ripple.keyTimes = @[ @0, @0.25, @0.5, @1 ];
        ripple.duration = 0.95;
        ripple.beginTime = CACurrentMediaTime() + i * 0.1;
        ripple.repeatCount = HUGE_VALF;
        [_bars[i] addAnimation:ripple forKey:@"ripple"];
    }
}
@end

/// A pill-shaped button that calls a block.
@interface ZGButton : NSButton
@property(copy) void (^onPress)(void);
+ (instancetype)buttonWithTitle:(NSString*)title primary:(BOOL)primary action:(void (^)(void))action;
@end

@implementation ZGButton
+ (instancetype)buttonWithTitle:(NSString*)title primary:(BOOL)primary action:(void (^)(void))action {
    ZGButton* button = [ZGButton new];
    button.bordered = NO;
    button.wantsLayer = YES;
    button.layer.cornerRadius = 8;
    button.layer.backgroundColor = (primary ? zg::theme::accent() : [NSColor colorWithWhite:1 alpha:0.14]).CGColor;
    button.attributedTitle = [[NSAttributedString alloc]
        initWithString:title
            attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSForegroundColorAttributeName : NSColor.whiteColor}];
    button.onPress = action;
    button.target = button;
    button.action = @selector(pressed);
    const CGFloat width = ceil(button.attributedTitle.size.width) + 28;
    button.frame = NSMakeRect(0, 0, width, 30);
    return button;
}
- (void)pressed {
    if (self.onPress) self.onPress();
}
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
    return YES;
}
@end

namespace zg {
namespace {

constexpr CGFloat kWidth = 540, kPadding = 18, kIndicator = 32, kGap = 14;
constexpr CGFloat kTextWidth = kWidth - 2 * kPadding - kIndicator - kGap;

NSTextField* makeLabel(NSFont* font, NSColor* color, int lines) {
    NSTextField* label = [NSTextField wrappingLabelWithString:@""];
    label.font = font;
    label.textColor = color;
    label.maximumNumberOfLines = lines;
    label.selectable = NO;
    label.cell.truncatesLastVisibleLine = YES;
    return label;
}

CGFloat heightOf(NSTextField* label) {
    if (!label.stringValue.length) return 0;
    return ceil([label.cell cellSizeForBounds:NSMakeRect(0, 0, kTextWidth, 2000)].height);
}

/// The end of a long transcript matters most.
NSString* tail(NSString* text, NSUInteger limit) {
    if (text.length <= limit) return text;
    const NSRange space = [text rangeOfString:@" " options:0 range:NSMakeRange(text.length - limit, limit)];
    return [@"…" stringByAppendingString:[text substringFromIndex:space.length ? space.location + 1 : text.length - limit]];
}

} // namespace

struct Hud::Impl {
    NSPanel* panel;
    NSView* content;
    ZGIndicator* indicator;
    NSTextField *title, *detail;
    NSMutableArray<ZGButton*>* buttons = [NSMutableArray array];

    bool listening = false, shown = false;
    NSString* transcript = @"";
    Activity activity = Activity::None;
    NSString* label = @"";

    enum class Card { None, Message, Problem, Question } card = Card::None;
    NSString *cardTitle = @"", *cardDetail = @"";
    uint64_t cardNumber = 0;

    void setButtons(NSArray<ZGButton*>* wanted) {
        for (ZGButton* button in buttons) [button removeFromSuperview];
        [buttons setArray:wanted];
        for (ZGButton* button in buttons) [content addSubview:button];
    }

    void setCard(Card kind, NSString* text, NSString* more, double seconds) {
        card = kind;
        cardTitle = text;
        cardDetail = more;
        const uint64_t number = ++cardNumber;
        if (seconds > 0)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (number == cardNumber) clearCard();
            });
        render();
    }

    void clearCard() {
        if (card == Card::None) return;
        card = Card::None;
        ++cardNumber;
        setButtons(@[]);
        render();
    }

    void render() {
        const bool busy = activity != Activity::None;
        NSString* status = activity == Activity::Acting ? label : busy ? @"Thinking…" : @"";
        NSString *first = @"", *second = @"";
        if (card != Card::None) {
            first = cardTitle;
            second = cardDetail;
        } else if (transcript.length) {
            first = tail(transcript, 100);
            second = status;
        } else if (busy) {
            first = status;
        } else if (listening) {
            first = @"Listening…";
        }
        if (!first.length) {
            hide();
            return;
        }
        title.stringValue = first;
        detail.stringValue = second;
        title.maximumNumberOfLines = card == Card::None ? 2 : 8;
        title.font = [NSFont systemFontOfSize:15 weight:card == Card::Question ? NSFontWeightSemibold : NSFontWeightMedium];
        title.textColor = !transcript.length && card == Card::None ? [NSColor colorWithWhite:1 alpha:0.6] : NSColor.whiteColor;
        indicator.working = busy && card != Card::Question && !(listening && !transcript.length);

        const CGFloat titleHeight = heightOf(title), detailHeight = heightOf(detail);
        const CGFloat buttonHeight = buttons.count ? 30 + 12 : 0;
        const CGFloat text = titleHeight + (detailHeight ? detailHeight + 4 : 0) + buttonHeight;
        const CGFloat height = std::max(text, 24.0) + 2 * 15;

        CGFloat top = height - 15 - std::max(0.0, (24 - text) / 2);
        const CGFloat left = kPadding + kIndicator + kGap;
        title.frame = NSMakeRect(left, top - titleHeight, kTextWidth, titleHeight);
        top -= titleHeight + 4;
        detail.frame = NSMakeRect(left, top - detailHeight, kTextWidth, detailHeight);
        indicator.frame = NSMakeRect(kPadding, height - 15 - 24 + (titleHeight > 24 ? 2 : 0), kIndicator, 24);
        CGFloat right = kWidth - kPadding;
        for (ZGButton* button in buttons) { // The first one ends up rightmost.
            right -= button.frame.size.width;
            [button setFrameOrigin:NSMakePoint(right, 15)];
            right -= 8;
        }
        panel.ignoresMouseEvents = buttons.count == 0;

        NSScreen* screen = NSScreen.mainScreen;
        const NSRect area = screen.visibleFrame;
        [panel setFrame:NSMakeRect(NSMidX(area) - kWidth / 2, NSMinY(area) + 18, kWidth, height) display:YES];
        show();
    }

    void show() {
        if (shown) return;
        shown = true;
        panel.alphaValue = 0;
        [panel orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
            context.duration = 0.14;
            panel.animator.alphaValue = 1;
        }];
    }

    void hide() {
        if (!shown) return;
        shown = false;
        [NSAnimationContext
            runAnimationGroup:^(NSAnimationContext* context) {
                context.duration = 0.25;
                panel.animator.alphaValue = 0;
            }
            completionHandler:^{
                if (!shown) [panel orderOut:nil];
            }];
    }
};

Hud::Hud() : impl_(std::make_unique<Impl>()) {
    Impl* impl = impl_.get();
    impl->panel = theme::makeOverlayPanel(NSMakeRect(0, 0, kWidth, 54));
    impl->panel.hasShadow = YES;
    impl->panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
    impl->panel.becomesKeyOnlyIfNeeded = YES;

    NSVisualEffectView* glass = [NSVisualEffectView new];
    glass.material = NSVisualEffectMaterialHUDWindow;
    glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    glass.state = NSVisualEffectStateActive;
    glass.maskImage = [NSImage imageWithSize:NSMakeSize(45, 45)
                                     flipped:NO
                              drawingHandler:^BOOL(NSRect rect) {
                                  [NSColor.blackColor set];
                                  [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:22 yRadius:22] fill];
                                  return YES;
                              }];
    glass.maskImage.capInsets = NSEdgeInsetsMake(22, 22, 22, 22);
    glass.maskImage.resizingMode = NSImageResizingModeStretch;
    // Darker than the system's own glass, so that white text stays readable over a white page.
    NSView* shade = [[NSView alloc] initWithFrame:glass.bounds];
    shade.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    shade.wantsLayer = YES;
    shade.layer.backgroundColor = [NSColor colorWithWhite:0.07 alpha:0.62].CGColor;
    shade.layer.cornerRadius = 22;
    shade.layer.borderWidth = 1;
    shade.layer.borderColor = [NSColor colorWithWhite:1 alpha:0.12].CGColor;
    [glass addSubview:shade];
    impl->panel.contentView = glass;
    impl->content = glass;

    impl->indicator = [[ZGIndicator alloc] initWithFrame:NSMakeRect(0, 0, kIndicator, 24)];
    impl->title = makeLabel([NSFont systemFontOfSize:15 weight:NSFontWeightMedium], NSColor.whiteColor, 2);
    impl->detail = makeLabel([NSFont systemFontOfSize:12.5], [NSColor colorWithWhite:1 alpha:0.66], 4);
    for (NSView* view in @[ impl->indicator, impl->title, impl->detail ]) [glass addSubview:view];
}

Hud::~Hud() { [impl_->panel orderOut:nil]; }

void Hud::listening(bool on) {
    impl_->listening = on;
    if (on) {
        impl_->transcript = @"";
        if (impl_->card == Impl::Card::Message || impl_->card == Impl::Card::Problem) impl_->clearCard();
    } else {
        impl_->indicator.level = 0;
    }
    impl_->render();
}

void Hud::heard(NSString* transcript, float level) {
    transcript = [transcript stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    impl_->indicator.level = level;
    if ([transcript isEqualToString:impl_->transcript] || !transcript.length) return;
    impl_->transcript = transcript;
    if (impl_->card == Impl::Card::Message) impl_->clearCard();
    impl_->render();
}

void Hud::activity(Activity activity, NSString* label) {
    impl_->activity = activity;
    impl_->label = label;
    if (activity == Activity::None && !impl_->listening) impl_->transcript = @"";
    impl_->render();
}

void Hud::say(NSString* text) {
    impl_->setButtons(@[]);
    impl_->setCard(Impl::Card::Message, text, @"", 2.2 + text.length * 0.055);
}

void Hud::problem(NSString* text, NSString* button, std::function<void()> action) {
    Impl* impl = impl_.get();
    impl->setButtons(button ? @[ [ZGButton buttonWithTitle:button
                                                   primary:YES
                                                    action:^{
                                                        impl->clearCard();
                                                        action();
                                                    }] ]
                            : @[]);
    impl->setCard(Impl::Card::Problem, text, @"", button ? 20 : 7);
}

void Hud::ask(NSString* title, NSString* detail, std::function<void(bool)> answer) {
    impl_->setButtons(@[
        [ZGButton buttonWithTitle:@"Yes" primary:YES action:^{ answer(true); }],
        [ZGButton buttonWithTitle:@"No" primary:NO action:^{ answer(false); }]
    ]);
    impl_->setCard(Impl::Card::Question, title, [detail stringByAppendingString:@"\nSay yes or no, or click."], 0);
}

void Hud::closeQuestion() {
    if (impl_->card == Impl::Card::Question) impl_->clearCard();
}

} // namespace zg

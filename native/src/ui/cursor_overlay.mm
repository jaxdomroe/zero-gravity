#include "ui/cursor_overlay.hpp"

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

#include <mutex>

#include "core/cursor_motion.hpp"
#include "ui/theme.hpp"

/// Forwards display refreshes to a block, so the cursor moves in step with the screen.
@interface ZGFrameTicker : NSObject
@property(copy) void (^onFrame)(void);
- (void)tick:(CADisplayLink*)link;
@end
@implementation ZGFrameTicker
- (void)tick:(CADisplayLink*)link {
    if (self.onFrame) self.onFrame();
}
@end

namespace zg {
namespace {

constexpr CGFloat kSize = 112; // The panel. The tip of the arrow sits at its centre.
constexpr CGFloat kTip = kSize / 2;

/// An arrow with softened corners, tip at the origin, drawn with y pointing up.
CGPathRef makeArrow() {
    const CGPoint points[] = {{0, 0}, {8.1, -30.6}, {14.6, -18.5}, {28.1, -15.1}};
    CGMutablePathRef path = CGPathCreateMutable();
    constexpr CGFloat radii[] = {2.0, 3.0, 2.8, 3.0};
    CGPathMoveToPoint(path, nullptr, (points[3].x + points[0].x) / 2, (points[3].y + points[0].y) / 2);
    for (int i = 0; i < 4; ++i) {
        const CGPoint corner = points[i], next = points[(i + 1) % 4];
        CGPathAddArcToPoint(path, nullptr, corner.x, corner.y, next.x, next.y, radii[i]);
    }
    CGPathCloseSubpath(path);
    return path;
}

} // namespace

struct CursorOverlay::Impl {
    NSPanel* panel;
    CALayer *root, *halo;
    CAShapeLayer* arrow;
    CADisplayLink* link;
    ZGFrameTicker* ticker = [ZGFrameTicker new];

    std::mutex mutex;
    CursorMotion motion;
    CFTimeInterval startedAt = 0;
    CGPoint position{};
    dispatch_semaphore_t arrival = nil;
    bool visible = false;

    void place(CGPoint point) { [panel setFrameOrigin:NSMakePoint(point.x - kTip, theme::flip(point.y) - kTip)]; }

    void onFrame() {
        CGPoint point;
        {
            std::lock_guard lock(mutex);
            const double elapsed = CACurrentMediaTime() - startedAt;
            const Point now = motion.at(elapsed);
            point = position = CGPointMake(now.x, now.y);
            if (elapsed >= motion.duration()) {
                link.paused = YES;
                if (arrival) dispatch_semaphore_signal(arrival);
                arrival = nil;
            }
        }
        place(point);
    }
};

CursorOverlay::CursorOverlay() : impl_(std::make_unique<Impl>()) {
    Impl* impl = impl_.get();
    impl->panel = theme::makeOverlayPanel(NSMakeRect(0, 0, kSize, kSize));
    NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kSize, kSize)];
    view.wantsLayer = YES;
    impl->panel.contentView = view;
    const CGFloat scale = NSScreen.mainScreen.backingScaleFactor;

    impl->halo = [CALayer layer];
    impl->halo.bounds = CGRectMake(0, 0, 42, 42);
    impl->halo.position = CGPointMake(kTip + 10, kTip - 14);
    impl->halo.cornerRadius = 21;
    impl->halo.backgroundColor = [theme::accent() colorWithAlphaComponent:0.28].CGColor;
    impl->halo.opacity = 0;
    [view.layer addSublayer:impl->halo];

    impl->root = [CALayer layer];
    impl->root.frame = CGRectMake(kTip, kTip, 0, 0); // Zero size: scaling keeps the tip on the target.
    [view.layer addSublayer:impl->root];

    impl->arrow = [CAShapeLayer layer];
    CGPathRef path = makeArrow();
    impl->arrow.path = path;
    CGPathRelease(path);
    impl->arrow.fillColor = theme::accent().CGColor;
    impl->arrow.strokeColor = NSColor.whiteColor.CGColor;
    impl->arrow.lineWidth = 1.8;
    impl->arrow.lineJoin = kCALineJoinRound;
    impl->arrow.contentsScale = scale;
    impl->arrow.shadowColor = NSColor.blackColor.CGColor;
    impl->arrow.shadowOpacity = 0.35;
    impl->arrow.shadowRadius = 3;
    impl->arrow.shadowOffset = CGSizeMake(0, -1.5);
    [impl->root addSublayer:impl->arrow];

    impl->ticker.onFrame = ^{ impl->onFrame(); };
    impl->link = [view displayLinkWithTarget:impl->ticker selector:@selector(tick:)];
    impl->link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    impl->link.paused = YES;
    [impl->link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];

    const CGRect main = CGDisplayBounds(CGMainDisplayID());
    impl->position = CGPointMake(CGRectGetMidX(main), CGRectGetMidY(main));
    impl->motion = CursorMotion({impl->position.x, impl->position.y}, {impl->position.x, impl->position.y});
    impl->place(impl->position);
}

CursorOverlay::~CursorOverlay() {
    [impl_->link invalidate];
    [impl_->panel orderOut:nil];
}

void CursorOverlay::glideTo(CGPoint target, const std::function<bool()>& cancelled) {
    show();
    dispatch_semaphore_t arrival = dispatch_semaphore_create(0);
    {
        std::lock_guard lock(impl_->mutex);
        impl_->motion = CursorMotion({impl_->position.x, impl_->position.y}, {target.x, target.y});
        impl_->startedAt = CACurrentMediaTime();
        impl_->arrival = arrival;
    }
    Impl* impl = impl_.get();
    dispatch_async(dispatch_get_main_queue(), ^{ impl->link.paused = NO; });

    // The time limit covers a sleeping display, which stops delivering frames.
    for (int waited = 0; waited < 50; ++waited) {
        if (dispatch_semaphore_wait(arrival, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) == 0) return;
        if (!cancelled()) continue;
        std::lock_guard lock(impl_->mutex);
        const Point here{impl_->position.x, impl_->position.y};
        impl_->motion = CursorMotion(here, here);
        return;
    }
}

void CursorOverlay::follow(CGPoint point) {
    Impl* impl = impl_.get();
    {
        std::lock_guard lock(impl->mutex);
        impl->position = point;
        impl->motion = CursorMotion({point.x, point.y}, {point.x, point.y});
    }
    dispatch_async(dispatch_get_main_queue(), ^{ impl->place(point); });
}

void CursorOverlay::pulse() {
    Impl* impl = impl_.get();
    dispatch_async(dispatch_get_main_queue(), ^{
        CABasicAnimation* press = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        press.fromValue = @1;
        press.toValue = @0.8;
        press.duration = 0.07;
        press.autoreverses = YES;
        [impl->root addAnimation:press forKey:@"press"];

        CAShapeLayer* ring = [CAShapeLayer layer];
        ring.frame = CGRectMake(kTip - 18, kTip - 18, 36, 36);
        CGPathRef circle = CGPathCreateWithEllipseInRect(CGRectMake(0, 0, 36, 36), nullptr);
        ring.path = circle;
        CGPathRelease(circle);
        ring.fillColor = nil;
        ring.strokeColor = theme::accent().CGColor;
        ring.lineWidth = 2.5;
        ring.opacity = 0;
        [impl->panel.contentView.layer insertSublayer:ring atIndex:0];
        CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        grow.fromValue = @0.2;
        grow.toValue = @1.2;
        CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @0.9;
        fade.toValue = @0;
        CAAnimationGroup* group = [CAAnimationGroup animation];
        group.animations = @[ grow, fade ];
        group.duration = 0.4;
        group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{ [ring removeFromSuperlayer]; }];
        [ring addAnimation:group forKey:@"ripple"];
        [CATransaction commit];
    });
}

void CursorOverlay::highlight(CGRect area) {
    dispatch_async(dispatch_get_main_queue(), ^{
        const CGRect padded = CGRectInset(area, -6, -6);
        NSPanel* panel = theme::makeOverlayPanel(
            NSMakeRect(padded.origin.x, theme::flip(CGRectGetMaxY(padded)), padded.size.width, padded.size.height));
        NSView* view = [NSView new];
        view.wantsLayer = YES;
        view.layer.borderColor = theme::accent().CGColor;
        view.layer.borderWidth = 2.5;
        view.layer.cornerRadius = 8;
        view.layer.backgroundColor = [theme::accent() colorWithAlphaComponent:0.12].CGColor;
        panel.contentView = view;
        [panel orderFrontRegardless];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [NSAnimationContext
                runAnimationGroup:^(NSAnimationContext* context) {
                    context.duration = 0.35;
                    panel.animator.alphaValue = 0;
                }
                completionHandler:^{ [panel orderOut:nil]; }];
        });
    });
}

void CursorOverlay::setMood(Mood mood) {
    Impl* impl = impl_.get();
    dispatch_async(dispatch_get_main_queue(), ^{
        [impl->halo removeAllAnimations];
        impl->halo.opacity = 0;
        if (mood == Mood::Idle) return;
        CABasicAnimation* breathe = [CABasicAnimation animationWithKeyPath:@"opacity"];
        breathe.fromValue = @0.15;
        breathe.toValue = @1;
        CABasicAnimation* swell = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        swell.fromValue = @0.8;
        swell.toValue = @1.25;
        CAAnimationGroup* group = [CAAnimationGroup animation];
        group.animations = @[ breathe, swell ];
        group.duration = mood == Mood::Typing ? 0.28 : 0.6;
        group.autoreverses = YES;
        group.repeatCount = HUGE_VALF;
        group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [impl->halo addAnimation:group forKey:@"mood"];
    });
}

void CursorOverlay::show() {
    Impl* impl = impl_.get();
    dispatch_async(dispatch_get_main_queue(), ^{
        impl->visible = true;
        impl->panel.alphaValue = 1;
        [impl->panel orderFrontRegardless];
    });
}

void CursorOverlay::hide() {
    Impl* impl = impl_.get();
    dispatch_async(dispatch_get_main_queue(), ^{
        impl->visible = false;
        [NSAnimationContext
            runAnimationGroup:^(NSAnimationContext* context) {
                context.duration = 0.3;
                impl->panel.animator.alphaValue = 0;
            }
            completionHandler:^{
                if (!impl->visible) [impl->panel orderOut:nil];
            }];
    });
}

CGPoint CursorOverlay::position() const {
    std::lock_guard lock(impl_->mutex);
    return impl_->position;
}

} // namespace zg

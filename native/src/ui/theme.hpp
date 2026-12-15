#pragma once

#import <AppKit/AppKit.h>

namespace zg::theme {

/// Claude's signature orange, #D97757.
inline NSColor* accent() { return [NSColor colorWithSRGBRed:0xD9 / 255.0 green:0x77 / 255.0 blue:0x57 / 255.0 alpha:1]; }

/// Above normal windows, menus, the Dock and full-screen apps.
inline constexpr NSWindowLevel kOverlayLevel = NSScreenSaverWindowLevel;

inline constexpr NSWindowCollectionBehavior kOverlayBehavior =
    NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary |
    NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;

/// Cocoa measures from the bottom left of the main display; everything else here measures from the top left.
inline CGFloat flip(CGFloat y) { return NSScreen.screens.firstObject.frame.size.height - y; }

inline NSPanel* makeOverlayPanel(NSRect frame) {
    NSPanel* panel = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.level = kOverlayLevel;
    panel.collectionBehavior = kOverlayBehavior;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = NO;
    panel.ignoresMouseEvents = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    return panel;
}

} // namespace zg::theme

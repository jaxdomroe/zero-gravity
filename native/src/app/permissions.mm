#include "app/permissions.hpp"

#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

namespace zg::permissions {
namespace {

void openSettings(NSString* page) {
    NSString* address = [@"x-apple.systempreferences:com.apple.preference.security?Privacy_" stringByAppendingString:page];
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:address]];
}

} // namespace

bool granted(Kind kind) {
    switch (kind) {
        case Kind::Microphone: return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized;
        case Kind::Accessibility: return AXIsProcessTrusted();
        case Kind::ScreenRecording: return CGPreflightScreenCaptureAccess();
    }
}

void request(Kind kind) {
    switch (kind) {
        case Kind::Microphone:
            if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusNotDetermined)
                [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL) {}];
            else openSettings(@"Microphone");
            return;
        case Kind::Accessibility:
            // Asking also adds Zero Gravity to the list, so that the user only has to flip the switch.
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef) @{(__bridge NSString*)kAXTrustedCheckOptionPrompt : @NO});
            openSettings(@"Accessibility");
            return;
        case Kind::ScreenRecording:
            if (!CGRequestScreenCaptureAccess()) openSettings(@"ScreenCapture");
            return;
    }
}

} // namespace zg::permissions

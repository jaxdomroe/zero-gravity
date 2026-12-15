#pragma once

#import <AppKit/AppKit.h>

#include <functional>
#include <string>

namespace zg {

/// Names of every installed app, for resolving what the user says.
NSArray<NSString*>* installedApps();

/// Finds an app by the name people use for it: "chrome", "Google Chrome" and "VS Code" all work.
NSURL* findApp(NSString* name);

bool isBrowser(NSString* bundleIdentifier);

/// Brings an app to the front, starting it if needed, and waits for its window.
/// @return an empty string, or what went wrong.
std::string openApp(NSString* name);

/// Opens an address in the browser the user is already in, or else their default one.
std::string openURL(NSString* address);

struct Screenshot {
    NSData* jpeg;
    int width = 0, height = 0;
    CGPoint origin{};  ///< Where the picture's top left corner is on the desktop.
    double scale = 1;  ///< Desktop points per picture pixel.
};

/// Captures the display that shows the frontmost window, without Zero Gravity's own overlays.
/// @return an empty string, or what went wrong.
std::string takeScreenshot(Screenshot& result);

/// Chooses a menu command by path, such as "File > Export as PDF…".
std::string chooseMenu(NSString* path, const std::function<void(CGPoint)>& onMenu);

} // namespace zg

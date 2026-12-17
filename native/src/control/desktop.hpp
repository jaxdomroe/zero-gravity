#pragma once

#import <AppKit/AppKit.h>

#include <functional>
#include <string>

#include "control/target.hpp"

namespace zg {

/// Names of every installed app, for resolving what the user says.
NSArray<NSString*>* installedApps();

/// Finds an app by the name people use for it: "chrome", "Google Chrome" and "VS Code" all work.
NSURL* findApp(NSString* name);

bool isBrowser(NSString* bundleIdentifier);

/// Opens an app, starting it if needed, and waits for its window. The app the user is in stays active.
/// @param pid  set to the opened app.
/// @return an empty string, or what went wrong.
std::string openApp(NSString* name, pid_t& pid);

/// Opens an address in `browser`, or in the user's default browser if that is not one.
std::string openURL(NSString* address, NSRunningApplication* browser, pid_t& pid);

struct Screenshot {
    NSData* jpeg;
    int width = 0, height = 0;
    CGPoint origin{};  ///< Where the picture's top left corner is on the desktop.
    bool wholeDisplay = false;
    double scale = 1;  ///< Desktop points per picture pixel.
};

/// Captures one window, even if others cover it, or the whole display it is on. Zero Gravity's own overlays are
/// never included.
/// @param display  a CGDirectDisplayID to capture that whole display instead, or 0.
/// @return an empty string, or what went wrong.
std::string takeScreenshot(const Address& window, bool wholeDisplay, Screenshot& result, uint32_t display = 0);

/// Chooses a menu command by path, such as "File > Export as PDF…".
std::string chooseMenu(id application, NSString* path, const std::function<void(CGPoint)>& onMenu);

} // namespace zg

#pragma once

#import <Foundation/Foundation.h>

/// The user's settings.json, which the agent reads too (agent/src/settings.ts).
namespace zg::settings {

/// Whether to listen for "Hey Zero Gravity". Off unless switched on, because it keeps the microphone open.
bool wakePhrase();

/// Leaves everything else in the file as it is.
/// @return nil, or why it could not be saved.
NSString* setWakePhrase(bool on);

} // namespace zg::settings

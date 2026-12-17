#pragma once

#import <Foundation/Foundation.h>

/// The user's settings.json, which the agent reads too (agent/src/settings.ts).
namespace zg::settings {

/// Whether to listen for "Hey Zero Gravity". Off unless switched on, because it keeps the microphone open.
bool wakePhrase();

/// Leaves everything else in the file as it is.
/// @return nil, or why it could not be saved.
NSString* setWakePhrase(bool on);

/// Automatic mode only asks before spending money and deleting for good. Manual mode, the default, also asks before
/// sending, deleting, installing and the like when the user did not ask for that.
bool automatic();
NSString* setAutomatic(bool on);

/// A setting that is a word, such as `model`, or nil if the file does not have it.
NSString* word(NSString* key);

/// Changes one setting and leaves everything else in the file as it is. nil removes it, so the default applies.
/// @return nil, or why it could not be saved.
NSString* set(NSString* key, id value);

} // namespace zg::settings

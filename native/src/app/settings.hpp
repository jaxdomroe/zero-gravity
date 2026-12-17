#pragma once

#import <Foundation/Foundation.h>

/// The user's settings.json, which the agent reads too (agent/src/settings.ts).
namespace zg::settings {

/// How the user starts talking to it. The talk key works in every one of these.
enum class Listening {
    PushToTalk, ///< Only with the talk key. The default, because the others keep the microphone open.
    WakePhrase, ///< Also after "Hey Zero Gravity".
    AlwaysOn,   ///< Everything it hears is an instruction.
};
Listening listening();

/// Leaves everything else in the file as it is.
/// @return nil, or why it could not be saved.
NSString* setListening(Listening listening);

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

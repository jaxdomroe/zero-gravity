#include "app/settings.hpp"

#include "app/paths.hpp"

namespace zg::settings {
namespace {

NSString* const kListening = @"listening";
NSString* const kWakePhrase = @"wakePhrase"; ///< Before there was `listening`: true for the wake phrase.

NSString* file() { return [paths::support() stringByAppendingPathComponent:@"settings.json"]; }

/// @return nil if there is a file that cannot be understood.
NSDictionary* load() {
    if (![NSFileManager.defaultManager fileExistsAtPath:file()]) return @{};
    NSData* data = [NSData dataWithContentsOfFile:file()];
    id settings = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [settings isKindOfClass:NSDictionary.class] ? settings : nil;
}

} // namespace

Listening listening() {
    NSString* chosen = word(kListening);
    if ([chosen isEqualToString:@"always_on"]) return Listening::AlwaysOn;
    if ([chosen isEqualToString:@"wake_phrase"]) return Listening::WakePhrase;
    if (chosen) return Listening::PushToTalk;
    id old = load()[kWakePhrase];
    return [old isKindOfClass:NSNumber.class] && [old boolValue] ? Listening::WakePhrase : Listening::PushToTalk;
}

NSString* setListening(Listening listening) {
    NSString* value = listening == Listening::AlwaysOn ? @"always_on" : listening == Listening::WakePhrase ? @"wake_phrase" : @"push_to_talk";
    if (NSString* problem = set(kListening, value)) return problem;
    return set(kWakePhrase, nil);
}

bool automatic() { return [word(@"mode") isEqualToString:@"automatic"]; }

NSString* setAutomatic(bool on) { return set(@"mode", on ? @"automatic" : nil); }

NSString* word(NSString* key) {
    id value = load()[key];
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

NSString* set(NSString* key, id value) {
    NSMutableDictionary* settings = [load() mutableCopy];
    if (!settings) return @"This could not be saved, because settings.json contains a mistake. Correct or delete that file first.";
    settings[key] = value;
    NSError* error = nil;
    NSData* data = [NSJSONSerialization dataWithJSONObject:settings
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:&error];
    [NSFileManager.defaultManager createDirectoryAtPath:paths::support() withIntermediateDirectories:YES attributes:nil error:nil];
    return [data writeToFile:file() options:NSDataWritingAtomic error:&error] ? nil : error.localizedDescription;
}

} // namespace zg::settings

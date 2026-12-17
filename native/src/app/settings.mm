#include "app/settings.hpp"

#include "app/paths.hpp"

namespace zg::settings {
namespace {

NSString* const kWakePhrase = @"wakePhrase";

NSString* file() { return [paths::support() stringByAppendingPathComponent:@"settings.json"]; }

/// @return nil if there is a file that cannot be understood.
NSDictionary* load() {
    if (![NSFileManager.defaultManager fileExistsAtPath:file()]) return @{};
    NSData* data = [NSData dataWithContentsOfFile:file()];
    id settings = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [settings isKindOfClass:NSDictionary.class] ? settings : nil;
}

} // namespace

bool wakePhrase() {
    id value = load()[kWakePhrase];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

NSString* setWakePhrase(bool on) { return set(kWakePhrase, @(on)); }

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
